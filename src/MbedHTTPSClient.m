#import "MbedHTTPSClient.h"

#include <sys/socket.h>
#include <sys/time.h>
#include <netdb.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

#include "psa/crypto.h"
#include "mbedtls/net_sockets.h"
#include "mbedtls/ssl.h"
#include "mbedtls/entropy.h"
#include "mbedtls/ctr_drbg.h"
#include "mbedtls/error.h"

@implementation MbedHTTPResponse
@end

static NSError *MbedMakeError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"MbedHTTPSClientError"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg ?: @"Unknown network error"}];
}

static void MbedEnsurePSAInit(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        psa_crypto_init();
    });
}

static NSData *MbedDecodeChunkedBody(NSData *rawBody) {
    const uint8_t *bytes = (const uint8_t *)rawBody.bytes;
    NSUInteger len = rawBody.length;
    NSUInteger pos = 0;
    NSMutableData *decoded = [NSMutableData dataWithCapacity:len];

    while (pos < len) {
        NSUInteger lineStart = pos;
        while (pos + 1 < len && !(bytes[pos] == '\r' && bytes[pos + 1] == '\n')) {
            pos++;
        }
        if (pos + 1 >= len) {
            break;
        }
        NSString *sizeLine = [[NSString alloc] initWithBytes:bytes + lineStart
                                                      length:pos - lineStart
                                                    encoding:NSASCIIStringEncoding];
        pos += 2; // skip \r\n

        if (!sizeLine) break;
        NSRange semi = [sizeLine rangeOfString:@";"];
        if (semi.location != NSNotFound) {
            sizeLine = [sizeLine substringToIndex:semi.location];
        }
        unsigned long chunkSize = strtoul([sizeLine UTF8String], NULL, 16);
        if (chunkSize == 0) {
            break;
        }
        if (pos + chunkSize > len) {
            [decoded appendBytes:bytes + pos length:len - pos];
            break;
        }
        [decoded appendBytes:bytes + pos length:chunkSize];
        pos += chunkSize;
        if (pos + 1 < len && bytes[pos] == '\r' && bytes[pos + 1] == '\n') {
            pos += 2;
        }
    }
    return decoded;
}

@implementation MbedHTTPSClient

+ (MbedHTTPResponse *)sendRequestWithMethod:(NSString *)method
                                  urlString:(NSString *)urlString
                                    headers:(NSDictionary *)headers
                                       body:(NSData *)body
                                    timeout:(NSTimeInterval)timeout {
    MbedEnsurePSAInit();
    MbedHTTPResponse *resp = [[MbedHTTPResponse alloc] init];

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || !url.host) {
        resp.error = MbedMakeError(-1, [NSString stringWithFormat:@"无效的 URL: %@", urlString]);
        return resp;
    }

    BOOL useTLS = [[url.scheme lowercaseString] isEqualToString:@"https"];
    NSString *host = url.host;
    NSString *port = url.port ? [url.port stringValue] : (useTLS ? @"443" : @"80");
    NSString *path = url.path.length > 0 ? url.path : @"/";
    if (url.query.length > 0) {
        path = [NSString stringWithFormat:@"%@?%@", path, url.query];
    }

    // Build HTTP/1.1 request
    NSMutableString *reqHead = [NSMutableString stringWithFormat:@"%@ %@ HTTP/1.1\r\n", method ?: @"GET", path];
    if (url.port) {
        [reqHead appendFormat:@"Host: %@:%@\r\n", host, port];
    } else {
        [reqHead appendFormat:@"Host: %@\r\n", host];
    }
    [reqHead appendString:@"User-Agent: AISiri6/1.0 (iPhone4s; iOS 6.1.3)\r\n"];
    [reqHead appendString:@"Accept: */*\r\n"];
    [reqHead appendString:@"Connection: close\r\n"];

    for (NSString *key in headers) {
        [reqHead appendFormat:@"%@: %@\r\n", key, headers[key]];
    }
    if (body) {
        [reqHead appendFormat:@"Content-Length: %lu\r\n", (unsigned long)body.length];
    }
    [reqHead appendString:@"\r\n"];

    NSMutableData *wireRequest = [NSMutableData dataWithData:[reqHead dataUsingEncoding:NSUTF8StringEncoding]];
    if (body) {
        [wireRequest appendData:body];
    }

    mbedtls_net_context server_fd;
    mbedtls_entropy_context entropy;
    mbedtls_ctr_drbg_context ctr_drbg;
    mbedtls_ssl_context ssl;
    mbedtls_ssl_config conf;

    mbedtls_net_init(&server_fd);
    mbedtls_entropy_init(&entropy);
    mbedtls_ctr_drbg_init(&ctr_drbg);
    mbedtls_ssl_init(&ssl);
    mbedtls_ssl_config_init(&conf);

    int ret = 0;
    NSMutableData *rawResponse = [NSMutableData data];

    do {
        ret = mbedtls_net_connect(&server_fd, [host UTF8String], [port UTF8String], MBEDTLS_NET_PROTO_TCP);
        if (ret != 0) {
            resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"TCP 连接失败 (%@:%@, code=%d)", host, port, ret]);
            break;
        }

        // Apply socket timeout
        struct timeval tv;
        int sec = (int)(timeout > 0 ? timeout : 30);
        tv.tv_sec = sec;
        tv.tv_usec = 0;
        setsockopt(server_fd.fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(server_fd.fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        if (useTLS) {
            const char *pers = "aisiri6_tls_client";
            ret = mbedtls_ctr_drbg_seed(&ctr_drbg, mbedtls_entropy_func, &entropy,
                                        (const unsigned char *)pers, strlen(pers));
            if (ret != 0) {
                resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"随机数初始化失败 (%d)", ret]);
                break;
            }

            ret = mbedtls_ssl_config_defaults(&conf,
                                              MBEDTLS_SSL_IS_CLIENT,
                                              MBEDTLS_SSL_TRANSPORT_STREAM,
                                              MBEDTLS_SSL_PRESET_DEFAULT);
            if (ret != 0) {
                resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"TLS 配置失败 (%d)", ret]);
                break;
            }

            // Skip CA verification to avoid expired/missing root CAs on iOS 6.1.3
            mbedtls_ssl_conf_authmode(&conf, MBEDTLS_SSL_VERIFY_NONE);
            mbedtls_ssl_conf_rng(&conf, mbedtls_ctr_drbg_random, &ctr_drbg);

            ret = mbedtls_ssl_setup(&ssl, &conf);
            if (ret != 0) {
                resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"TLS Setup 失败 (%d)", ret]);
                break;
            }

            ret = mbedtls_ssl_set_hostname(&ssl, [host UTF8String]);
            if (ret != 0) {
                resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"SNI 设置失败 (%d)", ret]);
                break;
            }

            mbedtls_ssl_set_bio(&ssl, &server_fd, mbedtls_net_send, mbedtls_net_recv, NULL);

            while ((ret = mbedtls_ssl_handshake(&ssl)) != 0) {
                if (ret != MBEDTLS_ERR_SSL_WANT_READ && ret != MBEDTLS_ERR_SSL_WANT_WRITE) {
                    char errbuf[128] = {0};
                    mbedtls_strerror(ret, errbuf, sizeof(errbuf));
                    resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"TLS 握手失败: %s (-0x%04X)", errbuf, -ret]);
                    break;
                }
            }
            if (resp.error) break;
        }

        // Write full request
        const unsigned char *sendPtr = (const unsigned char *)wireRequest.bytes;
        size_t totalToSend = wireRequest.length;
        size_t sent = 0;

        while (sent < totalToSend) {
            if (useTLS) {
                ret = mbedtls_ssl_write(&ssl, sendPtr + sent, totalToSend - sent);
                if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) {
                    continue;
                }
            } else {
                ret = mbedtls_net_send(&server_fd, sendPtr + sent, totalToSend - sent);
            }
            if (ret <= 0) {
                resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"发送请求失败 (%d)", ret]);
                break;
            }
            sent += (size_t)ret;
        }
        if (resp.error) break;

        // Read response until EOF
        unsigned char buf[4096];
        for (;;) {
            if (useTLS) {
                ret = mbedtls_ssl_read(&ssl, buf, sizeof(buf));
                if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) {
                    continue;
                }
                if (ret == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY || ret == 0) {
                    break;
                }
                if (ret < 0) {
                    if (rawResponse.length > 0) {
                        // Some servers close TCP abruptly after sending full response
                        break;
                    }
                    resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"读取 TLS 响应失败 (-0x%04X)", -ret]);
                    break;
                }
            } else {
                ret = mbedtls_net_recv(&server_fd, buf, sizeof(buf));
                if (ret == 0) break;
                if (ret < 0) {
                    if (rawResponse.length > 0) break;
                    resp.error = MbedMakeError(ret, [NSString stringWithFormat:@"读取 HTTP 响应失败 (%d)", ret]);
                    break;
                }
            }
            [rawResponse appendBytes:buf length:(NSUInteger)ret];
        }
    } while (0);

    if (useTLS) {
        mbedtls_ssl_close_notify(&ssl);
    }
    mbedtls_net_free(&server_fd);
    mbedtls_ssl_free(&ssl);
    mbedtls_ssl_config_free(&conf);
    mbedtls_ctr_drbg_free(&ctr_drbg);
    mbedtls_entropy_free(&entropy);

    if (resp.error) {
        return resp;
    }

    // Parse HTTP headers & body
    NSData *sep = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange headerRange = [rawResponse rangeOfData:sep options:0 range:NSMakeRange(0, rawResponse.length)];
    if (headerRange.location == NSNotFound) {
        resp.error = MbedMakeError(-2, @"无效的 HTTP 响应格式");
        return resp;
    }

    NSData *headerData = [rawResponse subdataWithRange:NSMakeRange(0, headerRange.location)];
    NSUInteger bodyStart = headerRange.location + headerRange.length;
    NSData *bodyData = [rawResponse subdataWithRange:NSMakeRange(bodyStart, rawResponse.length - bodyStart)];

    NSString *headerStr = [[NSString alloc] initWithData:headerData encoding:NSUTF8StringEncoding];
    if (!headerStr) {
        headerStr = [[NSString alloc] initWithData:headerData encoding:NSISOLatin1StringEncoding];
    }

    NSArray *lines = [headerStr componentsSeparatedByString:@"\r\n"];
    if (lines.count > 0) {
        NSArray *statusParts = [lines[0] componentsSeparatedByString:@" "];
        if (statusParts.count >= 2) {
            resp.statusCode = [statusParts[1] integerValue];
        }
    }

    NSMutableDictionary *respHeaders = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i < lines.count; i++) {
        NSString *line = lines[i];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            NSString *k = [[line substringToIndex:colon.location] lowercaseString];
            NSString *v = [[line substringFromIndex:colon.location + 1]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            respHeaders[k] = v;
        }
    }
    resp.headers = respHeaders;

    NSString *te = [respHeaders[@"transfer-encoding"] lowercaseString];
    if (te && [te rangeOfString:@"chunked"].location != NSNotFound) {
        resp.body = MbedDecodeChunkedBody(bodyData);
    } else {
        resp.body = bodyData;
    }

    return resp;
}

@end
