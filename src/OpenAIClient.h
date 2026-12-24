#import <Foundation/Foundation.h>

typedef void (^AISiriTextCompletion)(NSString *text, NSError *error);
typedef void (^AISiriDataCompletion)(NSData *data, NSError *error);

@interface OpenAIClient : NSObject

@property (nonatomic, copy, readonly) NSString *lastAssistantReply;

+ (instancetype)sharedClient;

- (void)resetConversation;

- (void)transcribeAudioFileAtPath:(NSString *)filePath
                       completion:(AISiriTextCompletion)completion;

- (void)sendChatMessage:(NSString *)userText
             completion:(AISiriTextCompletion)completion;

- (void)synthesizeSpeechForText:(NSString *)text
                     completion:(AISiriDataCompletion)completion;

// Synchronous multimodal image analysis (call from background thread)
- (NSString *)analyzeImageData:(NSData *)jpegData prompt:(NSString *)prompt;

@end
