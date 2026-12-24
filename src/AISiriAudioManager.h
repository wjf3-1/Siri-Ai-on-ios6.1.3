#import <Foundation/Foundation.h>

@interface AISiriAudioManager : NSObject

@property (nonatomic, assign, readonly) BOOL isRecording;

+ (instancetype)sharedManager;

- (BOOL)startRecordingWithError:(NSError **)error;
- (NSString *)stopRecording; // returns WAV file path
- (void)cancelRecording;
- (float)currentPowerLevel;  // normalized 0.0 ~ 1.0 for Siri mic meter

- (void)speakTextLocally:(NSString *)text;
- (void)playAudioData:(NSData *)audioData;
- (void)stopSpeaking;

@end
