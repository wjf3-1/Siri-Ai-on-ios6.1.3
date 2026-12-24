#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, AISiriTTSMode) {
    AISiriTTSModeLocal = 0,
    AISiriTTSModeOpenAI = 1,
    AISiriTTSModeDisabled = 2
};

@interface AISiriPrefs : NSObject

@property (nonatomic, assign, readonly) BOOL enabled;
@property (nonatomic, assign, readonly) BOOL enableSearch;
@property (nonatomic, copy, readonly) NSString *baseURL;
@property (nonatomic, copy, readonly) NSString *apiKey;
@property (nonatomic, copy, readonly) NSString *chatModel;
@property (nonatomic, copy, readonly) NSString *sttModel;
@property (nonatomic, copy, readonly) NSString *sttLanguage;
@property (nonatomic, copy, readonly) NSString *systemPrompt;
@property (nonatomic, assign, readonly) AISiriTTSMode ttsMode;
@property (nonatomic, copy, readonly) NSString *ttsModel;
@property (nonatomic, copy, readonly) NSString *ttsVoice;

+ (instancetype)sharedPrefs;
- (void)reload;
- (void)updatePreferenceKey:(NSString *)key value:(id)value;

@end
