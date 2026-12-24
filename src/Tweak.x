#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>

#import "AISiriPrefs.h"
#import "AISiriAudioManager.h"
#import "OpenAIClient.h"

#pragma mark - Private iOS 6 Siri / SAObjects Declarations

@protocol AFSpeechDelegate <NSObject>
@optional
- (void)assistantConnectionSpeechRecordingWillBegin:(id)connection;
- (void)assistantConnectionSpeechRecordingDidBegin:(id)connection;
- (void)assistantConnectionSpeechRecordingDidEnd:(id)connection;
- (void)assistantConnectionSpeechRecordingDidCancel:(id)connection;
- (void)assistantConnection:(id)connection speechRecordingDidFail:(NSError *)error;
- (void)assistantConnection:(id)connection didRecognizeSpeechPhrases:(NSArray *)phrases correctionIdentifier:(NSString *)correctionId;
- (void)assistantConnection:(id)connection didRecognizePhrases:(NSArray *)phrases correctionIdentifier:(NSString *)correctionId;
- (void)assistantConnection:(id)connection speechRecognized:(id)recognized;
@end

@protocol AFConnectionDelegate <NSObject>
@optional
- (void)assistantConnection:(id)connection receivedCommand:(id)command;
- (void)assistantConnectionRequestFinished:(id)connection;
- (void)assistantConnection:(id)connection requestFailedWithError:(NSError *)error requestClass:(NSString *)requestClass;
@end

@interface AFConnection : NSObject
@property (nonatomic, assign) id<AFConnectionDelegate> delegate;
@property (nonatomic, assign) id<AFSpeechDelegate> speechDelegate;
+ (BOOL)assistantIsSupportedForLanguageCode:(NSString *)languageCode error:(NSError **)error;
- (void)preheat;
- (void)startSpeechRequestWithOptions:(id)options;
- (void)startRequestWithCorrectedText:(NSString *)text forSpeechIdentifier:(NSString *)speechId;
- (void)stopSpeechWithOptions:(id)options;
- (void)stopSpeech;
- (void)cancelSpeech;
- (void)cancelRequest;
- (void)endSession;
- (float)averagePower;
- (float)peakPower;
@end

@interface AFPreferences : NSObject
- (BOOL)assistantIsEnabled;
- (NSData *)birthCertificateDataForLanguageCode:(NSString *)languageCode;
@end

@interface AFSpeechToken : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) NSInteger confidenceScore;
@property (nonatomic, assign) BOOL removeSpaceBefore;
@property (nonatomic, assign) BOOL removeSpaceAfter;
@end

@interface AFSpeechInterpretation : NSObject
@property (nonatomic, copy) NSArray *tokens;
@end

@interface AFSpeechPhrase : NSObject
@property (nonatomic, copy) NSArray *interpretations;
@end

// SAObjects dynamic constructors
@interface AceObject : NSObject
@property (nonatomic, copy) NSString *aceId;
@property (nonatomic, copy) NSString *refId;
- (void)setProperty:(id)property forKey:(NSString *)key;
@end

@interface SAUIAssistantUtteranceView : AceObject
+ (id)assistantUtteranceView;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *speakableText;
@property (nonatomic, copy) NSString *dialogIdentifier;
@end

@interface SAUIAddViews : AceObject
+ (id)addViews;
@property (nonatomic, copy) NSString *dialogPhase;
@property (nonatomic, copy) NSArray *views;
@end

#pragma mark - Helper Functions to Build Native iOS 6 Siri Bubbles

static void AISiriLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSLog(@"[AISiri6] %@", msg);
    NSString *line = [NSString stringWithFormat:@"%@ [AISiri6] %@\n", [NSDate date], msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/aisiri6.log"];
    if (!fh) {
        [line writeToFile:@"/tmp/aisiri6.log" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } else {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static NSString *AISiriNewUUID(void) {
    CFUUIDRef uuid = CFUUIDCreate(kCFAllocatorDefault);
    NSString *str = (__bridge_transfer NSString *)CFUUIDCreateString(kCFAllocatorDefault, uuid);
    CFRelease(uuid);
    return str;
}

static void AISiriEnsureSAObjectsLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/SAObjects.framework/SAObjects", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/AssistantServices.framework/AssistantServices", RTLD_LAZY);
    });
}

static NSArray *AISiriBuildAFSpeechPhrases(NSString *userText) {
    AISiriEnsureSAObjectsLoaded();
    Class tokenCls = NSClassFromString(@"AFSpeechToken");
    Class interpCls = NSClassFromString(@"AFSpeechInterpretation");
    Class phraseCls = NSClassFromString(@"AFSpeechPhrase");
    if (!tokenCls || !interpCls || !phraseCls) return nil;

    id token = [[tokenCls alloc] init];
    if ([token respondsToSelector:@selector(setText:)]) [token setText:userText ?: @""];
    if ([token respondsToSelector:@selector(setConfidenceScore:)]) [token setConfidenceScore:1000];
    if ([token respondsToSelector:@selector(setRemoveSpaceBefore:)]) [token setRemoveSpaceBefore:YES];
    if ([token respondsToSelector:@selector(setRemoveSpaceAfter:)]) [token setRemoveSpaceAfter:YES];

    id interp = [[interpCls alloc] init];
    if ([interp respondsToSelector:@selector(setTokens:)]) [interp setTokens:@[token]];

    id phrase = [[phraseCls alloc] init];
    if ([phrase respondsToSelector:@selector(setInterpretations:)]) [phrase setInterpretations:@[interp]];
    return @[phrase];
}

static id AISiriBuildUtteranceAddViews(NSString *replyText, NSString *refId, BOOL temporary) {
    AISiriEnsureSAObjectsLoaded();
    Class utteranceCls = NSClassFromString(@"SAUIAssistantUtteranceView");
    Class addViewsCls = NSClassFromString(@"SAUIAddViews");
    if (!utteranceCls || !addViewsCls) {
        AISiriLog(@"Missing SAObjects classes");
        return nil;
    }

    @try {
        id utterance = [utteranceCls respondsToSelector:@selector(assistantUtteranceView)]
            ? [utteranceCls assistantUtteranceView]
            : [[utteranceCls alloc] init];
        if ([utterance respondsToSelector:@selector(setAceId:)]) [utterance setAceId:AISiriNewUUID()];
        if ([utterance respondsToSelector:@selector(setText:)]) [utterance setText:replyText ?: @""];
        if ([utterance respondsToSelector:@selector(setSpeakableText:)]) [utterance setSpeakableText:@""];
        if ([utterance respondsToSelector:@selector(setDialogIdentifier:)]) [utterance setDialogIdentifier:@"AISiri6Reply"];

        id addViews = [addViewsCls respondsToSelector:@selector(addViews)]
            ? [addViewsCls addViews]
            : [[addViewsCls alloc] init];
        if ([addViews respondsToSelector:@selector(setAceId:)]) [addViews setAceId:AISiriNewUUID()];
        if ([addViews respondsToSelector:@selector(setRefId:)]) [addViews setRefId:refId];
        if ([addViews respondsToSelector:@selector(setDialogPhase:)]) {
            [addViews setDialogPhase:temporary ? @"Reflection" : @"Completion"];
        }
        if ([addViews respondsToSelector:@selector(setProperty:forKey:)]) {
            [(AceObject *)addViews setProperty:@(temporary) forKey:@"temporary"];
            [(AceObject *)addViews setProperty:@(NO) forKey:@"scrollToTop"];
        }
        if ([addViews respondsToSelector:@selector(setViews:)]) [addViews setViews:@[utterance]];
        return addViews;
    } @catch (NSException *ex) {
        AISiriLog(@"BuildUtteranceAddViews exception: %@ - %@", ex.name, ex.reason);
        return nil;
    }
}

#pragma mark - Global Request State & Auto-Stop VAD

static NSTimer *gVADTimer = nil;
static NSTimeInterval gRecordingStartTime = 0;
static NSTimeInterval gLastSpeechTime = 0;
static BOOL gHasDetectedVoice = NO;
static NSString *gCurrentRefId = nil;
static BOOL gRequestInFlight = NO;
static __weak AFConnection *gActiveConnection = nil;

static void AISiriStopVADTimer(void) {
    if (gVADTimer) {
        [gVADTimer invalidate];
        gVADTimer = nil;
    }
}

static void AISiriDeliverReplyToConnection(AFConnection *conn, NSString *replyText, BOOL speak) {
    if (!conn) return;
    AISiriLog(@"Delivering reply: %@", replyText);
    @try {
        id addViews = AISiriBuildUtteranceAddViews(replyText, gCurrentRefId, NO);
        id delegate = conn.delegate;
        if (addViews && delegate) {
            if ([delegate respondsToSelector:@selector(_addViews:)]) {
                [delegate performSelector:@selector(_addViews:) withObject:addViews];
            } else if ([delegate respondsToSelector:@selector(_handleAddViewsCommand:)]) {
                [delegate performSelector:@selector(_handleAddViewsCommand:) withObject:addViews];
            }
        }
        if ([delegate respondsToSelector:@selector(assistantConnectionRequestFinished:)]) {
            [delegate assistantConnectionRequestFinished:conn];
        }
    } @catch (NSException *ex) {
        AISiriLog(@"DeliverReply exception: %@ - %@", ex.name, ex.reason);
    }

    if (!speak || replyText.length == 0) return;

    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    if (prefs.ttsMode == AISiriTTSModeLocal) {
        [[AISiriAudioManager sharedManager] speakTextLocally:replyText];
    } else if (prefs.ttsMode == AISiriTTSModeOpenAI) {
        [[OpenAIClient sharedClient] synthesizeSpeechForText:replyText completion:^(NSData *data, NSError *error) {
            if (data && !error) {
                [[AISiriAudioManager sharedManager] playAudioData:data];
            } else {
                // Fallback to local iOS 6 speech engine if OpenAI TTS fails
                [[AISiriAudioManager sharedManager] speakTextLocally:replyText];
            }
        }];
    }
}

static void AISiriProcessUserText(AFConnection *conn, NSString *userText) {
    if (!conn) return;
    AISiriLog(@"Recognized user text: %@", userText);

    if ([userText rangeOfString:@"清空对话"].location != NSNotFound ||
        [userText rangeOfString:@"新对话"].location != NSNotFound) {
        [[OpenAIClient sharedClient] resetConversation];
        AISiriDeliverReplyToConnection(conn, @"好的，已为你开启新的对话。", YES);
        gRequestInFlight = NO;
        return;
    }

    // Show user's spoken text in the native iOS 6.1.3 Siri bubble
    @try {
        NSArray *phrases = AISiriBuildAFSpeechPhrases(userText);
        if (phrases && [conn.speechDelegate respondsToSelector:@selector(assistantConnection:didRecognizeSpeechPhrases:correctionIdentifier:)]) {
            [conn.speechDelegate assistantConnection:conn didRecognizeSpeechPhrases:phrases correctionIdentifier:gCurrentRefId];
        } else if (phrases && [conn.speechDelegate respondsToSelector:@selector(assistantConnection:didRecognizePhrases:correctionIdentifier:)]) {
            [conn.speechDelegate assistantConnection:conn didRecognizePhrases:phrases correctionIdentifier:gCurrentRefId];
        }
    } @catch (NSException *ex) {
        AISiriLog(@"SpeechPhrases exception: %@ - %@", ex.name, ex.reason);
    }

    [[OpenAIClient sharedClient] sendChatMessage:userText completion:^(NSString *reply, NSError *error) {
        gRequestInFlight = NO;
        if (error || reply.length == 0) {
            NSString *errMsg = error.localizedDescription ?: @"AI 请求失败，请检查网络和设置。";
            AISiriLog(@"Chat error: %@", errMsg);
            AISiriDeliverReplyToConnection(conn, errMsg, NO);
            return;
        }
        AISiriDeliverReplyToConnection(conn, reply, YES);
    }];
}

static void AISiriFinishRecordingAndTranscribe(AFConnection *conn) {
    AISiriStopVADTimer();
    AISiriAudioManager *audio = [AISiriAudioManager sharedManager];
    if (!audio.isRecording) {
        return;
    }

    NSString *wavPath = [audio stopRecording];
    AISiriLog(@"Recording stopped, wav=%@", wavPath);
    @try {
        if ([conn.speechDelegate respondsToSelector:@selector(assistantConnectionSpeechRecordingDidEnd:)]) {
            [conn.speechDelegate assistantConnectionSpeechRecordingDidEnd:conn];
        }
    } @catch (NSException *ex) {
        AISiriLog(@"SpeechRecordingDidEnd exception: %@ - %@", ex.name, ex.reason);
    }

    if (!wavPath) {
        gRequestInFlight = NO;
        AISiriDeliverReplyToConnection(conn, @"录音失败，请重试。", NO);
        return;
    }

    [[OpenAIClient sharedClient] transcribeAudioFileAtPath:wavPath completion:^(NSString *text, NSError *error) {
        if (error || text.length == 0) {
            gRequestInFlight = NO;
            NSString *errMsg = error.localizedDescription ?: @"没有听清楚，请再说一次。";
            AISiriLog(@"Transcribe error: %@", errMsg);
            AISiriDeliverReplyToConnection(conn, errMsg, NO);
            return;
        }
        AISiriProcessUserText(conn, text);
    }];
}

@interface AISiriVADHelper : NSObject
+ (void)onVADTick:(NSTimer *)timer;
@end

@implementation AISiriVADHelper
+ (void)onVADTick:(NSTimer *)timer {
    AFConnection *conn = gActiveConnection;
    AISiriAudioManager *audio = [AISiriAudioManager sharedManager];
    if (!conn || !audio.isRecording) {
        AISiriStopVADTimer();
        return;
    }

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    float level = [audio currentPowerLevel];

    if (level > 0.22f) {
        gHasDetectedVoice = YES;
        gLastSpeechTime = now;
    }

    NSTimeInterval elapsed = now - gRecordingStartTime;
    NSTimeInterval silence = now - gLastSpeechTime;

    // Auto-stop after 1.6s of silence once speech was detected, or max 15s total, or 5s of pure silence
    if ((gHasDetectedVoice && elapsed > 0.8 && silence > 1.6) ||
        (!gHasDetectedVoice && elapsed > 5.0) ||
        elapsed > 15.0) {
        AISiriFinishRecordingAndTranscribe(conn);
    }
}
@end

#pragma mark - Logos Hooks for iOS 6.1.3 SpringBoard Siri

%hook AFPreferences

- (BOOL)assistantIsEnabled {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (prefs.enabled) {
        return YES;
    }
    return %orig;
}

- (NSData *)birthCertificateDataForLanguageCode:(NSString *)languageCode {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (prefs.enabled) {
        NSData *origData = %orig;
        if (origData && origData.length > 0) {
            return origData;
        }
        return [@"AISIRI6_BIRTH_CERT_OK" dataUsingEncoding:NSUTF8StringEncoding];
    }
    return %orig;
}

%end

%hook AFConnection

+ (BOOL)assistantIsSupportedForLanguageCode:(NSString *)languageCode error:(NSError **)error {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (prefs.enabled) {
        if (error) *error = nil;
        return YES;
    }
    return %orig;
}

- (void)preheat {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (prefs.enabled) {
        NSLog(@"[AISiri6] Bypassed AFConnection preheat");
        return;
    }
    %orig;
}

- (void)startSpeechRequestWithOptions:(id)options {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (!prefs.enabled) {
        %orig;
        return;
    }

    NSLog(@"[AISiri6] Intercepted startSpeechRequestWithOptions:");
    gActiveConnection = self;
    gCurrentRefId = AISiriNewUUID();
    gRequestInFlight = YES;

    if ([self.speechDelegate respondsToSelector:@selector(assistantConnectionSpeechRecordingWillBegin:)]) {
        [self.speechDelegate assistantConnectionSpeechRecordingWillBegin:self];
    }

    NSError *recErr = nil;
    BOOL started = [[AISiriAudioManager sharedManager] startRecordingWithError:&recErr];
    if (!started) {
        NSLog(@"[AISiri6] Failed to start recording: %@", recErr);
        gRequestInFlight = NO;
        if ([self.speechDelegate respondsToSelector:@selector(assistantConnection:speechRecordingDidFail:)]) {
            [self.speechDelegate assistantConnection:self speechRecordingDidFail:recErr];
        }
        return;
    }

    if ([self.speechDelegate respondsToSelector:@selector(assistantConnectionSpeechRecordingDidBegin:)]) {
        [self.speechDelegate assistantConnectionSpeechRecordingDidBegin:self];
    }

    gRecordingStartTime = [NSDate timeIntervalSinceReferenceDate];
    gLastSpeechTime = gRecordingStartTime;
    gHasDetectedVoice = NO;

    AISiriStopVADTimer();
    gVADTimer = [NSTimer scheduledTimerWithTimeInterval:0.12
                                                 target:[AISiriVADHelper class]
                                               selector:@selector(onVADTick:)
                                               userInfo:nil
                                                repeats:YES];
}

- (void)startRequestWithCorrectedText:(NSString *)text forSpeechIdentifier:(NSString *)speechId {
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];
    [prefs reload];
    if (!prefs.enabled) {
        %orig;
        return;
    }

    NSLog(@"[AISiri6] Intercepted corrected text: %@", text);
    gActiveConnection = self;
    gCurrentRefId = AISiriNewUUID();
    gRequestInFlight = YES;
    AISiriProcessUserText(self, text);
}

- (void)stopSpeechWithOptions:(id)options {
    if (![AISiriPrefs sharedPrefs].enabled) {
        %orig;
        return;
    }
    NSLog(@"[AISiri6] Intercepted stopSpeechWithOptions:");
    AISiriFinishRecordingAndTranscribe(self);
}

- (void)stopSpeech {
    if (![AISiriPrefs sharedPrefs].enabled) {
        %orig;
        return;
    }
    NSLog(@"[AISiri6] Intercepted stopSpeech");
    AISiriFinishRecordingAndTranscribe(self);
}

- (void)cancelSpeech {
    if (![AISiriPrefs sharedPrefs].enabled) {
        %orig;
        return;
    }
    NSLog(@"[AISiri6] Intercepted cancelSpeech");
    AISiriStopVADTimer();
    [[AISiriAudioManager sharedManager] cancelRecording];
    [[AISiriAudioManager sharedManager] stopSpeaking];
    gRequestInFlight = NO;
    if ([self.speechDelegate respondsToSelector:@selector(assistantConnectionSpeechRecordingDidCancel:)]) {
        [self.speechDelegate assistantConnectionSpeechRecordingDidCancel:self];
    }
}

- (void)cancelRequest {
    if (![AISiriPrefs sharedPrefs].enabled) {
        %orig;
        return;
    }
    AISiriStopVADTimer();
    [[AISiriAudioManager sharedManager] cancelRecording];
    [[AISiriAudioManager sharedManager] stopSpeaking];
    gRequestInFlight = NO;
    if ([self.speechDelegate respondsToSelector:@selector(assistantConnectionSpeechRecordingDidCancel:)]) {
        [self.speechDelegate assistantConnectionSpeechRecordingDidCancel:self];
    }
}

- (void)endSession {
    if (![AISiriPrefs sharedPrefs].enabled) {
        %orig;
        return;
    }
    AISiriStopVADTimer();
    [[AISiriAudioManager sharedManager] cancelRecording];
    [[AISiriAudioManager sharedManager] stopSpeaking];
    gRequestInFlight = NO;
}

- (float)averagePower {
    if ([AISiriPrefs sharedPrefs].enabled && [AISiriAudioManager sharedManager].isRecording) {
        // Native Siri expects dB-like negative values (-60 to 0)
        float norm = [[AISiriAudioManager sharedManager] currentPowerLevel];
        return -60.0f + norm * 60.0f;
    }
    return %orig;
}

- (float)peakPower {
    if ([AISiriPrefs sharedPrefs].enabled && [AISiriAudioManager sharedManager].isRecording) {
        float norm = [[AISiriAudioManager sharedManager] currentPowerLevel];
        return -60.0f + norm * 60.0f;
    }
    return %orig;
}

%end

%ctor {
    NSLog(@"[AISiri6] Loaded into SpringBoard on iOS 6! (Made by 微积分)");
    AISiriEnsureSAObjectsLoaded();
}
