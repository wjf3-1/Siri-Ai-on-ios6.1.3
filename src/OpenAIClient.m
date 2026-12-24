#import "OpenAIClient.h"
#import "MbedHTTPSClient.h"
#import "AISiriPrefs.h"
#import "AISiriDeviceTools.h"
#include "mbedtls/base64.h"

static NSString *AISiriBase64Encode(NSData *data) {
    if (!data || data.length == 0) return @"";
    size_t outLen = 0;
    mbedtls_base64_encode(NULL, 0, &outLen, (const unsigned char *)data.bytes, data.length);
    if (outLen == 0) return @"";
    unsigned char *buf = (unsigned char *)malloc(outLen + 1);
    if (!buf) return @"";
    size_t written = 0;
    int ret = mbedtls_base64_encode(buf, outLen, &written, (const unsigned char *)data.bytes, data.length);
    NSString *result = nil;
    if (ret == 0) {
        buf[written] = '\0';
        result = [[NSString alloc] initWithBytes:buf length:written encoding:NSASCIIStringEncoding];
    }
    free(buf);
    return result ?: @"";
}

@interface OpenAIClient ()
@property (nonatomic, strong) NSMutableArray *conversationHistory;
@property (nonatomic, copy, readwrite) NSString *lastAssistantReply;
@property (nonatomic, assign) NSTimeInterval lastTurnTimestamp;
@end

@implementation OpenAIClient

+ (instancetype)sharedClient {
    static OpenAIClient *client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[self alloc] init];
    });
    return client;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _conversationHistory = [NSMutableArray array];
    }
    return self;
}

- (void)resetConversation {
    @synchronized (self.conversationHistory) {
        [self.conversationHistory removeAllObjects];
    }
}

static NSError *OpenAIMakeError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"AISiriOpenAIError"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg ?: @"请求失败"}];
}

- (void)transcribeAudioFileAtPath:(NSString *)filePath
                       completion:(AISiriTextCompletion)completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
        [prefs reload];

        if (prefs.apiKey.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(-100, @"请先在系统设置 -> AI Siri 6 中填写 API Key"));
            });
            return;
        }

        NSData *audioData = [NSData dataWithContentsOfFile:filePath];
        if (!audioData || audioData.length < 100) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(-101, @"没有录到有效语音"));
            });
            return;
        }

        NSString *lowerSTT = [prefs.sttModel lowercaseString];
        BOOL useOmniChatAudio = ([lowerSTT rangeOfString:@"omni"].location != NSNotFound ||
                                 [lowerSTT rangeOfString:@"audio"].location != NSNotFound);

        if (useOmniChatAudio) {
            NSString *b64 = AISiriBase64Encode(audioData);
            NSString *dataURI = [NSString stringWithFormat:@"data:audio/wav;base64,%@", b64];
            NSDictionary *payload = @{
                @"model": prefs.sttModel,
                @"enable_thinking": @NO,
                @"max_tokens": @512,
                @"messages": @[
                    @{
                        @"role": @"user",
                        @"content": @[
                            @{
                                @"type": @"input_audio",
                                @"input_audio": @{
                                    @"data": dataURI,
                                    @"format": @"wav"
                                }
                            },
                            @{
                                @"type": @"text",
                                @"text": @"请准确转录这段音频中人说的话，只输出说话原文，不要添加任何解释或前缀。如果音频里完全没有人声，请只输出：NONE"
                            }
                        ]
                    }
                ]
            };

            NSData *jsonBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
            NSString *url = [NSString stringWithFormat:@"%@/chat/completions", prefs.baseURL];
            NSDictionary *headers = @{
                @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
                @"Content-Type": @"application/json"
            };

            MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                                  urlString:url
                                                                    headers:headers
                                                                       body:jsonBody
                                                                    timeout:35];
            if (resp.error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, resp.error);
                });
                return;
            }
            if (resp.statusCode < 200 || resp.statusCode >= 300) {
                NSString *errBody = [[NSString alloc] initWithData:resp.body encoding:NSUTF8StringEncoding] ?: @"";
                NSString *msg = [NSString stringWithFormat:@"语音识别错误 (%ld): %@", (long)resp.statusCode,
                                 errBody.length > 160 ? [errBody substringToIndex:160] : errBody];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, OpenAIMakeError(resp.statusCode, msg));
                });
                return;
            }

            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:resp.body options:0 error:nil];
            NSString *text = nil;
            if ([json isKindOfClass:[NSDictionary class]]) {
                NSArray *choices = json[@"choices"];
                if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
                    NSDictionary *msgObj = choices[0][@"message"];
                    if ([msgObj isKindOfClass:[NSDictionary class]]) {
                        text = msgObj[@"content"];
                    }
                }
            }
            NSString *trimmed = [text isKindOfClass:[NSString class]]
                ? [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                : @"";

            if (trimmed.length == 0 || [[trimmed uppercaseString] isEqualToString:@"NONE"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, OpenAIMakeError(-102, @"没有听清楚，请再说一次"));
                });
                return;
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(trimmed, nil);
            });
            return;
        }

        NSString *boundary = @"----AISiri6Boundary7MA4YWxkTrZu0gW";
        NSMutableData *body = [NSMutableData data];

        // model field
        [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:[@"Content-Disposition: form-data; name=\"model\"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:[[NSString stringWithFormat:@"%@\r\n", prefs.sttModel] dataUsingEncoding:NSUTF8StringEncoding]];

        // language field
        if (prefs.sttLanguage.length > 0) {
            [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
            [body appendData:[@"Content-Disposition: form-data; name=\"language\"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
            [body appendData:[[NSString stringWithFormat:@"%@\r\n", prefs.sttLanguage] dataUsingEncoding:NSUTF8StringEncoding]];
        }

        // file field
        [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:[@"Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:[@"Content-Type: audio/wav\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:audioData];
        [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];

        NSString *url = [NSString stringWithFormat:@"%@/audio/transcriptions", prefs.baseURL];
        NSDictionary *headers = @{
            @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
            @"Content-Type": [NSString stringWithFormat:@"multipart/form-data; boundary=%@", boundary]
        };

        MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                              urlString:url
                                                                headers:headers
                                                                   body:body
                                                                timeout:30];
        if (resp.error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, resp.error);
            });
            return;
        }

        if (resp.statusCode < 200 || resp.statusCode >= 300) {
            NSString *errBody = [[NSString alloc] initWithData:resp.body encoding:NSUTF8StringEncoding] ?: @"";
            NSString *msg = [NSString stringWithFormat:@"STT 接口错误 (%ld): %@", (long)resp.statusCode,
                             errBody.length > 160 ? [errBody substringToIndex:160] : errBody];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(resp.statusCode, msg));
            });
            return;
        }

        NSError *jsonErr = nil;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:resp.body options:0 error:&jsonErr];
        NSString *text = [json isKindOfClass:[NSDictionary class]] ? json[@"text"] : nil;
        if (![text isKindOfClass:[NSString class]] || text.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(-102, @"语音识别结果为空"));
            });
            return;
        }

        NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(trimmed, nil);
        });
    });
}

- (void)sendChatMessage:(NSString *)userText
             completion:(AISiriTextCompletion)completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
        [prefs reload];

        if (prefs.apiKey.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(-100, @"请先在系统设置 -> AI Siri 6 中填写 API Key"));
            });
            return;
        }

        NSMutableArray *messages = [NSMutableArray array];
        NSString *fullSystemPrompt = [NSString stringWithFormat:@"%@\n重要规则：当用户要求开关手电筒、调亮度、调音量、查电量/时间、打开App、控制音乐、设倒计时、定指定时间闹钟、拍照识物/看眼前物体、看屏幕/截屏、记备忘/读备忘、读写剪贴板、打开网页、锁屏或打电话时，必须调用对应的工具函数，绝对不要仅用文字假装完成。", prefs.systemPrompt];
        [messages addObject:@{@"role": @"system", @"content": fullSystemPrompt}];

        @synchronized (self.conversationHistory) {
            // Auto-reset stale conversation after 5 minutes to keep tool-calling sharp
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (self.lastTurnTimestamp > 0 && (now - self.lastTurnTimestamp) > 300.0) {
                [self.conversationHistory removeAllObjects];
            }
            self.lastTurnTimestamp = now;

            // Keep last 4 turns (8 messages) to stay light & prevent history drift
            if (self.conversationHistory.count > 8) {
                [self.conversationHistory removeObjectsInRange:NSMakeRange(0, self.conversationHistory.count - 8)];
            }
            [messages addObjectsFromArray:self.conversationHistory];
        }
        [messages addObject:@{@"role": @"user", @"content": userText ?: @""}];

        // Avoid Qwen enable_search + tools conflict on local device control requests
        BOOL looksLikeDeviceCmd = NO;
        NSArray *cmdKeywords = @[
            @"手电筒", @"闪光灯", @"亮度", @"调亮", @"调暗", @"最亮", @"最暗",
            @"音量", @"静音", @"电量", @"多少电", @"还有多少电",
            @"打开", @"启动", @"音乐", @"下一首", @"上一首", @"暂停",
            @"倒计时", @"计时", @"定时器", @"闹钟", @"叫我",
            @"打电话", @"拨打", @"锁屏",
            @"拍照", @"拍张照", @"看看", @"看一下", @"帮我看", @"识物",
            @"眼前", @"镜头", @"手里", @"手上", @"面前", @"桌上",
            @"这是什么", @"什么东西", @"什么品牌", @"什么型号",
            @"看屏幕", @"截屏", @"屏幕上",
            @"备忘", @"记一下", @"记一条", @"笔记", @"剪贴板", @"复制", @"网址", @"网页",
            @"换个声音", @"换声音", @"换音色", @"音色", @"男声", @"女声", @"本机语音", @"真人语音",
            @"扮演", @"人设", @"角色", @"恢复默认"
        ];
        for (NSString *kw in cmdKeywords) {
            if ([userText rangeOfString:kw].location != NSNotFound) {
                looksLikeDeviceCmd = YES;
                break;
            }
        }

        NSMutableDictionary *payload = [NSMutableDictionary dictionaryWithDictionary:@{
            @"model": prefs.chatModel,
            @"messages": messages,
            @"tools": [AISiriDeviceTools openAIToolDefinitions],
            @"tool_choice": looksLikeDeviceCmd ? @"required" : @"auto",
            @"max_tokens": @1500
        }];
        NSString *lowerURL = [prefs.baseURL lowercaseString];
        NSString *lowerModel = [prefs.chatModel lowercaseString];
        if ([lowerURL rangeOfString:@"qianwen"].location != NSNotFound ||
            [lowerURL rangeOfString:@"dashscope"].location != NSNotFound ||
            [lowerModel rangeOfString:@"qwen"].location != NSNotFound) {
            payload[@"enable_thinking"] = @NO;
        }
        if (prefs.enableSearch && !looksLikeDeviceCmd) {
            payload[@"enable_search"] = @YES;
        }

        NSError *jsonErr = nil;
        NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonErr];
        if (!body) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, jsonErr ?: OpenAIMakeError(-103, @"JSON 序列化失败"));
            });
            return;
        }

        NSString *url = [NSString stringWithFormat:@"%@/chat/completions", prefs.baseURL];
        NSDictionary *headers = @{
            @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
            @"Content-Type": @"application/json"
        };

        MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                              urlString:url
                                                                headers:headers
                                                                   body:body
                                                                timeout:45];
        if (resp.error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, resp.error);
            });
            return;
        }

        if (resp.statusCode < 200 || resp.statusCode >= 300) {
            NSString *errBody = [[NSString alloc] initWithData:resp.body encoding:NSUTF8StringEncoding] ?: @"";
            NSString *msg = [NSString stringWithFormat:@"对话接口错误 (%ld): %@", (long)resp.statusCode,
                             errBody.length > 160 ? [errBody substringToIndex:160] : errBody];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(resp.statusCode, msg));
            });
            return;
        }

        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:resp.body options:0 error:&jsonErr];
        NSString *reply = nil;
        NSArray *toolCalls = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSArray *choices = json[@"choices"];
            if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
                NSDictionary *first = choices[0];
                NSDictionary *message = first[@"message"];
                if ([message isKindOfClass:[NSDictionary class]]) {
                    reply = message[@"content"];
                    if ([message[@"tool_calls"] isKindOfClass:[NSArray class]]) {
                        toolCalls = message[@"tool_calls"];
                    }
                }
            }
        }

        BOOL executedTool = NO;
        // Fallback: if the model verbally promised to take a photo without emitting tool_calls, trigger camera directly!
        if (toolCalls.count == 0 && [reply isKindOfClass:[NSString class]]) {
            if ([reply rangeOfString:@"这就拍照"].location != NSNotFound ||
                [reply rangeOfString:@"拍一张照片"].location != NSNotFound ||
                [reply rangeOfString:@"拍照帮您看看"].location != NSNotFound ||
                [reply rangeOfString:@"拍照帮你看看"].location != NSNotFound) {
                NSDictionary *argsDict = @{@"question": userText ?: @"请识别画面中的物体"};
                NSData *argsData = [NSJSONSerialization dataWithJSONObject:argsDict options:0 error:nil];
                NSString *argsStr = [[NSString alloc] initWithData:argsData encoding:NSUTF8StringEncoding] ?: @"{}";
                reply = [AISiriDeviceTools executeToolNamed:@"take_photo_and_analyze" argumentsJSON:argsStr];
                executedTool = YES;
            }
        }
        if (toolCalls.count == 0 && looksLikeDeviceCmd && !executedTool) {
            NSString *raw = [[NSString alloc] initWithData:resp.body encoding:NSUTF8StringEncoding] ?: @"";
            NSString *logLine = [NSString stringWithFormat:@"%@ [AISiri6] No tool_calls! raw=%@\n", [NSDate date], raw.length > 400 ? [raw substringToIndex:400] : raw];
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/aisiri6.log"];
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:[logLine dataUsingEncoding:NSUTF8StringEncoding]];
                [fh closeFile];
            }
        }
        if (toolCalls.count > 0) {
            NSMutableArray *toolResults = [NSMutableArray array];
            for (NSDictionary *tc in toolCalls) {
                NSDictionary *fn = tc[@"function"];
                NSString *fnName = [fn isKindOfClass:[NSDictionary class]] ? fn[@"name"] : nil;
                NSString *fnArgs = [fn isKindOfClass:[NSDictionary class]] ? fn[@"arguments"] : nil;
                if ([fnName isKindOfClass:[NSString class]] && fnName.length > 0) {
                    NSString *res = [AISiriDeviceTools executeToolNamed:fnName argumentsJSON:fnArgs];
                    executedTool = YES;
                    NSString *logLine = [NSString stringWithFormat:@"%@ [AISiri6] Tool executed: %@(%@) -> %@\n", [NSDate date], fnName, fnArgs ?: @"", res ?: @""];
                    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/aisiri6.log"];
                    if (fh) {
                        [fh seekToEndOfFile];
                        [fh writeData:[logLine dataUsingEncoding:NSUTF8StringEncoding]];
                        [fh closeFile];
                    }
                    if (res.length > 0) {
                        [toolResults addObject:res];
                    }
                }
            }
            if (toolResults.count > 0) {
                reply = [toolResults componentsJoinedByString:@" "];
            }
        }

        if (![reply isKindOfClass:[NSString class]] || reply.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, OpenAIMakeError(-104, @"AI 回复内容为空"));
            });
            return;
        }

        NSString *trimmedReply = [reply stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        self.lastAssistantReply = trimmedReply;
        // Only save normal chat turns to history so tool-calling isn't degraded by plain-text tool confirmations
        if (!executedTool) {
            @synchronized (self.conversationHistory) {
                [self.conversationHistory addObject:@{@"role": @"user", @"content": userText ?: @""}];
                [self.conversationHistory addObject:@{@"role": @"assistant", @"content": trimmedReply}];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(trimmedReply, nil);
        });
    });
}

- (NSString *)analyzeImageData:(NSData *)jpegData prompt:(NSString *)prompt {
    if (!jpegData || jpegData.length < 100) {
        return @"没有获取到有效图片，请重试。";
    }
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];

    NSString *b64 = AISiriBase64Encode(jpegData);
    NSString *dataURI = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", b64];
    NSString *q = prompt.length > 0 ? prompt : @"请用简洁、自然的中文描述这张图片里的内容，控制在2-3句话以内，不要使用 Markdown 符号。";

    NSDictionary *payload = @{
        @"model": prefs.sttModel.length > 0 ? prefs.sttModel : @"qwen3.8-omni-flash",
        @"enable_thinking": @NO,
        @"max_tokens": @1000,
        @"messages": @[
            @{
                @"role": @"system",
                @"content": @"你是运行在 iPhone 4s 上的多模态视觉 Siri 助手。请用简洁、自然、适合语音朗读的中文直接回答，控制在2-3句话以内，不要使用 Markdown 符号。"
            },
            @{
                @"role": @"user",
                @"content": @[
                    @{
                        @"type": @"image_url",
                        @"image_url": @{@"url": dataURI}
                    },
                    @{
                        @"type": @"text",
                        @"text": q
                    }
                ]
            }
        ]
    };

    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    NSString *url = [NSString stringWithFormat:@"%@/chat/completions", prefs.baseURL];
    NSDictionary *headers = @{
        @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
        @"Content-Type": @"application/json"
    };

    MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                          urlString:url
                                                            headers:headers
                                                               body:body
                                                            timeout:40];
    if (resp.error) {
        return [NSString stringWithFormat:@"视觉分析网络失败：%@", resp.error.localizedDescription];
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return [NSString stringWithFormat:@"视觉分析接口错误 (%ld)", (long)resp.statusCode];
    }

    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:resp.body options:0 error:nil];
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSArray *choices = json[@"choices"];
        if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
            NSDictionary *msg = choices[0][@"message"];
            NSString *content = [msg isKindOfClass:[NSDictionary class]] ? msg[@"content"] : nil;
            if ([content isKindOfClass:[NSString class]] && content.length > 0) {
                return [content stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
        }
    }
    return @"未能识别出图片内容，请对准后重试。";
}

- (void)synthesizeSpeechForText:(NSString *)text
                     completion:(AISiriDataCompletion)completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
        [prefs reload];

        NSString *lowerTTS = [prefs.ttsModel lowercaseString];
        BOOL useQwenTTS = ([lowerTTS rangeOfString:@"qwen"].location != NSNotFound);

        if (useQwenTTS) {
            NSURL *base = [NSURL URLWithString:prefs.baseURL];
            NSString *origin = base.port
                ? [NSString stringWithFormat:@"%@://%@:%@", base.scheme ?: @"https", base.host ?: @"", base.port]
                : [NSString stringWithFormat:@"%@://%@", base.scheme ?: @"https", base.host ?: @""];
            NSString *genURL = [NSString stringWithFormat:@"%@/api/v1/services/aigc/multimodal-generation/generation", origin];

            NSDictionary *payload = @{
                @"model": prefs.ttsModel,
                @"input": @{
                    @"text": text ?: @"",
                    @"voice": prefs.ttsVoice.length > 0 ? prefs.ttsVoice : @"Cherry",
                    @"language_type": @"Chinese"
                }
            };
            NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
            NSDictionary *headers = @{
                @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
                @"Content-Type": @"application/json"
            };

            MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                                  urlString:genURL
                                                                    headers:headers
                                                                       body:body
                                                                    timeout:25];
            if (resp.error || resp.statusCode < 200 || resp.statusCode >= 300 || resp.body.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, resp.error ?: OpenAIMakeError(resp.statusCode, @"Qwen TTS 请求失败"));
                });
                return;
            }

            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:resp.body options:0 error:nil];
            NSString *audioURL = nil;
            if ([json isKindOfClass:[NSDictionary class]]) {
                NSDictionary *output = json[@"output"];
                NSDictionary *audio = [output isKindOfClass:[NSDictionary class]] ? output[@"audio"] : nil;
                if ([audio isKindOfClass:[NSDictionary class]]) {
                    audioURL = audio[@"url"];
                }
            }
            if (![audioURL isKindOfClass:[NSString class]] || audioURL.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, OpenAIMakeError(-105, @"Qwen TTS 未返回音频链接"));
                });
                return;
            }

            MbedHTTPResponse *dl = [MbedHTTPSClient sendRequestWithMethod:@"GET"
                                                                urlString:audioURL
                                                                  headers:@{}
                                                                     body:nil
                                                                  timeout:25];
            if (dl.error || dl.statusCode < 200 || dl.statusCode >= 300 || dl.body.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (completion) completion(nil, dl.error ?: OpenAIMakeError(dl.statusCode, @"下载 TTS 音频失败"));
                });
                return;
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(dl.body, nil);
            });
            return;
        }

        NSDictionary *payload = @{
            @"model": prefs.ttsModel,
            @"input": text ?: @"",
            @"voice": prefs.ttsVoice,
            @"response_format": @"mp3"
        };

        NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        NSString *url = [NSString stringWithFormat:@"%@/audio/speech", prefs.baseURL];
        NSDictionary *headers = @{
            @"Authorization": [NSString stringWithFormat:@"Bearer %@", prefs.apiKey],
            @"Content-Type": @"application/json"
        };

        MbedHTTPResponse *resp = [MbedHTTPSClient sendRequestWithMethod:@"POST"
                                                              urlString:url
                                                                headers:headers
                                                                   body:body
                                                                timeout:30];
        if (resp.error || resp.statusCode < 200 || resp.statusCode >= 300 || resp.body.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, resp.error ?: OpenAIMakeError(resp.statusCode, @"TTS 接口请求失败"));
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(resp.body, nil);
        });
    });
}

@end
