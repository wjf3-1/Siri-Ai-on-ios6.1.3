#import "AISiriPrefs.h"

static NSString *const kAISiriPrefsPath = @"/var/mobile/Library/Preferences/com.aisiri6.prefs.plist";

@interface AISiriPrefs ()
@property (nonatomic, assign, readwrite) BOOL enabled;
@property (nonatomic, assign, readwrite) BOOL enableSearch;
@property (nonatomic, copy, readwrite) NSString *baseURL;
@property (nonatomic, copy, readwrite) NSString *apiKey;
@property (nonatomic, copy, readwrite) NSString *chatModel;
@property (nonatomic, copy, readwrite) NSString *sttModel;
@property (nonatomic, copy, readwrite) NSString *sttLanguage;
@property (nonatomic, copy, readwrite) NSString *systemPrompt;
@property (nonatomic, assign, readwrite) AISiriTTSMode ttsMode;
@property (nonatomic, copy, readwrite) NSString *ttsModel;
@property (nonatomic, copy, readwrite) NSString *ttsVoice;
@end

@implementation AISiriPrefs

+ (instancetype)sharedPrefs {
    static AISiriPrefs *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self reload];
    }
    return self;
}

static NSString *AISiriTrimString(id value, NSString *fallback) {
    if (![value isKindOfClass:[NSString class]]) {
        return fallback;
    }
    NSString *trimmed = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : fallback;
}

- (void)reload {
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:kAISiriPrefsPath];
    if (!dict) {
        dict = @{};
    }

    NSNumber *enabledNum = dict[@"enabled"];
    self.enabled = enabledNum ? [enabledNum boolValue] : YES;

    NSNumber *searchNum = dict[@"enableSearch"];
    self.enableSearch = searchNum ? [searchNum boolValue] : YES;

    NSString *rawURL = AISiriTrimString(dict[@"baseURL"], @"https://api.openai.com/v1");
    while ([rawURL hasSuffix:@"/"]) {
        rawURL = [rawURL substringToIndex:rawURL.length - 1];
    }
    self.baseURL = rawURL;

    self.apiKey = AISiriTrimString(dict[@"apiKey"], @"");
    self.chatModel = AISiriTrimString(dict[@"chatModel"], @"gpt-4o-mini");
    self.sttModel = AISiriTrimString(dict[@"sttModel"], @"whisper-1");
    self.sttLanguage = AISiriTrimString(dict[@"sttLanguage"], @"zh");
    self.systemPrompt = AISiriTrimString(
        dict[@"systemPrompt"],
        @"你是运行在 iPhone 4s (iOS 6) 上的 Siri 语音助手。请用简洁、自然、适合语音朗读的中文回答，尽量控制在2-3句话以内，不要使用 Markdown 符号。"
    );

    NSNumber *ttsModeNum = dict[@"ttsMode"];
    self.ttsMode = ttsModeNum ? (AISiriTTSMode)[ttsModeNum integerValue] : AISiriTTSModeLocal;
    self.ttsModel = AISiriTrimString(dict[@"ttsModel"], @"tts-1");
    self.ttsVoice = AISiriTrimString(dict[@"ttsVoice"], @"alloy");
}

- (void)updatePreferenceKey:(NSString *)key value:(id)value {
    if (!key || !value) return;
    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithContentsOfFile:kAISiriPrefsPath];
    if (!dict) {
        dict = [NSMutableDictionary dictionary];
    }
    dict[key] = value;
    [dict writeToFile:kAISiriPrefsPath atomically:YES];
    [self reload];
}

@end
