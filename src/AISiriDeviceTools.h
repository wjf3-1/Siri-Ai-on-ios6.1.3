#import <Foundation/Foundation.h>

@interface AISiriDeviceTools : NSObject

+ (NSArray *)openAIToolDefinitions;

// Executes a tool call on the main thread and returns a human-readable Chinese result string.
+ (NSString *)executeToolNamed:(NSString *)name argumentsJSON:(NSString *)argumentsJSON;

@end
