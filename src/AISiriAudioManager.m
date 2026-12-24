#import "AISiriAudioManager.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include <dlfcn.h>

@interface VSSpeechSynthesizer : NSObject
- (id)startSpeakingString:(NSString *)string withLanguageCode:(NSString *)languageCode;
- (id)startSpeakingString:(NSString *)string;
- (id)stopSpeakingAtNextBoundary:(int)boundary;
- (BOOL)isSpeaking;
@end

@interface AISiriAudioManager () <AVAudioRecorderDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) AVAudioRecorder *recorder;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) id localSynthesizer;
@property (nonatomic, copy) NSString *recordingPath;
@property (nonatomic, assign, readwrite) BOOL isRecording;
@end

@implementation AISiriAudioManager

+ (instancetype)sharedManager {
    static AISiriAudioManager *mgr = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mgr = [[self alloc] init];
    });
    return mgr;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _recordingPath = @"/tmp/aisiri6_input.wav";
        dlopen("/System/Library/PrivateFrameworks/VoiceServices.framework/VoiceServices", RTLD_LAZY);
    }
    return self;
}

- (void)configureAudioSessionForPlaybackAndRecord {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord error:&err];
    [session setActive:YES error:&err];

    // Force speaker output on iOS 6 instead of earpiece
    UInt32 routeOverride = kAudioSessionOverrideAudioRoute_Speaker;
    AudioSessionSetProperty(kAudioSessionProperty_OverrideAudioRoute, sizeof(routeOverride), &routeOverride);
}

- (BOOL)startRecordingWithError:(NSError **)error {
    [self stopSpeaking];
    [self configureAudioSessionForPlaybackAndRecord];

    [[NSFileManager defaultManager] removeItemAtPath:self.recordingPath error:nil];

    NSDictionary *settings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @16000.0,
        AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @16,
        AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsFloatKey: @NO
    };

    NSURL *url = [NSURL fileURLWithPath:self.recordingPath];
    self.recorder = [[AVAudioRecorder alloc] initWithURL:url settings:settings error:error];
    if (!self.recorder) {
        self.isRecording = NO;
        return NO;
    }

    self.recorder.delegate = self;
    self.recorder.meteringEnabled = YES;
    [self.recorder prepareToRecord];
    BOOL ok = [self.recorder record];
    self.isRecording = ok;
    return ok;
}

- (NSString *)stopRecording {
    if (!self.isRecording) {
        return nil;
    }
    [self.recorder stop];
    self.isRecording = NO;
    return self.recordingPath;
}

- (void)cancelRecording {
    if (self.isRecording) {
        [self.recorder stop];
        [self.recorder deleteRecording];
        self.isRecording = NO;
    }
}

- (float)currentPowerLevel {
    if (!self.isRecording || !self.recorder) {
        return 0.0f;
    }
    [self.recorder updateMeters];
    float db = [self.recorder averagePowerForChannel:0]; // -160 to 0
    if (db < -60.0f) return 0.0f;
    if (db >= 0.0f) return 1.0f;
    return (db + 60.0f) / 60.0f;
}

- (void)speakTextLocally:(NSString *)text {
    if (text.length == 0) return;
    [self stopSpeaking];
    [self configureAudioSessionForPlaybackAndRecord];

    Class vsClass = NSClassFromString(@"VSSpeechSynthesizer");
    if (!vsClass) return;

    if (!self.localSynthesizer) {
        self.localSynthesizer = [[vsClass alloc] init];
    }

    if ([self.localSynthesizer respondsToSelector:@selector(startSpeakingString:withLanguageCode:)]) {
        [self.localSynthesizer startSpeakingString:text withLanguageCode:@"zh-CN"];
    } else if ([self.localSynthesizer respondsToSelector:@selector(startSpeakingString:)]) {
        [self.localSynthesizer startSpeakingString:text];
    }
}

- (void)playAudioData:(NSData *)audioData {
    if (!audioData || audioData.length == 0) return;
    [self stopSpeaking];
    [self configureAudioSessionForPlaybackAndRecord];

    NSError *err = nil;
    self.player = [[AVAudioPlayer alloc] initWithData:audioData error:&err];
    if (self.player && !err) {
        self.player.delegate = self;
        [self.player prepareToPlay];
        [self.player play];
    }
}

- (void)stopSpeaking {
    if (self.player && self.player.isPlaying) {
        [self.player stop];
    }
    self.player = nil;

    if (self.localSynthesizer && [self.localSynthesizer respondsToSelector:@selector(stopSpeakingAtNextBoundary:)]) {
        [self.localSynthesizer stopSpeakingAtNextBoundary:0];
    }
}

@end
