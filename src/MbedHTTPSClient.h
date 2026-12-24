#import <Foundation/Foundation.h>

@interface MbedHTTPResponse : NSObject
@property (nonatomic, assign) NSInteger statusCode;
@property (nonatomic, strong) NSDictionary *headers;
@property (nonatomic, strong) NSData *body;
@property (nonatomic, strong) NSError *error;
@end

@interface MbedHTTPSClient : NSObject

+ (MbedHTTPResponse *)sendRequestWithMethod:(NSString *)method
                                  urlString:(NSString *)urlString
                                    headers:(NSDictionary *)headers
                                       body:(NSData *)body
                                    timeout:(NSTimeInterval)timeout;

@end
