#import "AISiriDeviceTools.h"
#import "AISiriAudioManager.h"
#import "AISiriPrefs.h"
#import "OpenAIClient.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#include <dlfcn.h>

static NSString *const kAISiriNotesPath = @"/var/mobile/Documents/AISiri6_Notes.txt";

#pragma mark - iOS 6.1.3 SpringBoard Private Interfaces

@interface UIApplication (AISiri6SpringBoard)
- (BOOL)launchApplicationWithIdentifier:(NSString *)identifier suspended:(BOOL)suspended;
@end

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
- (NSString *)displayName;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)allApplications;
@end

@interface SBMediaController : NSObject
+ (instancetype)sharedInstance;
- (BOOL)play;
- (BOOL)pause;
- (BOOL)togglePlayPause;
- (BOOL)changeTrack:(int)direction;
@end

@interface AVSystemController : NSObject
+ (instancetype)sharedAVSystemController;
- (BOOL)setVolumeTo:(float)volume forCategory:(NSString *)category;
@end

@interface SBUserAgent : NSObject
+ (instancetype)sharedUserAgent;
- (void)lockAndDimDevice;
@end

#pragma mark - Timer & Alarm Helper

@interface AISiriTimerManager : NSObject
+ (instancetype)sharedManager;
- (void)scheduleTimerWithSeconds:(NSInteger)seconds label:(NSString *)label;
@end

@implementation AISiriTimerManager {
    NSMutableArray *_timers;
}

+ (instancetype)sharedManager {
    static AISiriTimerManager *mgr = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mgr = [[self alloc] init];
    });
    return mgr;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _timers = [NSMutableArray array];
    }
    return self;
}

- (void)scheduleTimerWithSeconds:(NSInteger)seconds label:(NSString *)label {
    NSString *lbl = label.length > 0 ? [label copy] : @"闹钟提醒";
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)seconds
                                                  target:self
                                                selector:@selector(onTimerFired:)
                                                userInfo:lbl
                                                 repeats:NO];
    [_timers addObject:t];
}

- (void)onTimerFired:(NSTimer *)timer {
    NSString *lbl = [timer.userInfo isKindOfClass:[NSString class]] ? timer.userInfo : @"提醒";
    [_timers removeObject:timer];

    NSString *msg = [NSString stringWithFormat:@"%@时间到了！", lbl];
    AudioServicesPlaySystemSound(1005);
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [[AISiriAudioManager sharedManager] speakTextLocally:msg];

    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"AI Siri 6 提醒"
                                                    message:msg
                                                   delegate:nil
                                          cancelButtonTitle:@"知道了"
                                          otherButtonTitles:nil];
    [alert show];
}

@end

#pragma mark - AISiriDeviceTools Implementation

static AVCaptureSession *sTorchSession = nil;

@implementation AISiriDeviceTools

+ (NSArray *)openAIToolDefinitions {
    return @[
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"take_photo_and_analyze",
                @"description": @"使用 iPhone 4s 后置摄像头拍一张照片，并用多模态 AI 识别眼前的物体、翻译文字或解答题目",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"question": @{@"type": @"string", @"description": @"用户想问关于眼前画面的问题，例如：这是什么东西？或 翻译图中的英文"}
                    },
                    @"required": @[@"question"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"capture_screen_and_analyze",
                @"description": @"截取 iPhone 4s 当前屏幕画面，并用多模态 AI 解读或翻译屏幕上的内容",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"question": @{@"type": @"string", @"description": @"用户想问关于当前屏幕内容的问题"}
                    },
                    @"required": @[@"question"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_flashlight",
                @"description": @"打开或关闭 iPhone 4s 的手电筒（闪光灯）",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"on": @{@"type": @"boolean", @"description": @"true 为打开，false 为关闭"}
                    },
                    @"required": @[@"on"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_brightness",
                @"description": @"调节 iPhone 4s 的屏幕亮度",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"level": @{@"type": @"integer", @"description": @"亮度百分比，0 到 100 之间的整数"}
                    },
                    @"required": @[@"level"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_volume",
                @"description": @"调节 iPhone 4s 的媒体音量",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"level": @{@"type": @"integer", @"description": @"音量百分比，0 到 100 之间的整数"}
                    },
                    @"required": @[@"level"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"get_device_status",
                @"description": @"查询 iPhone 4s 当前电量、充电状态、屏幕亮度和系统当前时间",
                @"parameters": @{@"type": @"object", @"properties": @{}}
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"open_app",
                @"description": @"打开 iPhone 4s 上已安装的应用程序，例如设置、相机、照片、音乐、备忘录、时钟、天气、日历、计算器、短信、电话、Safari、Cydia、微信等",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"app_name": @{@"type": @"string", @"description": @"应用名称，如 相机、设置、音乐、Cydia、备忘录 等"}
                    },
                    @"required": @[@"app_name"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"open_url",
                @"description": @"使用 Safari 浏览器直接打开指定网址",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"url": @{@"type": @"string", @"description": @"完整网址，例如 https://www.baidu.com 或 https://www.bilibili.com"}
                    },
                    @"required": @[@"url"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"control_music",
                @"description": @"控制 iPhone 4s 本机音乐播放（播放、暂停、切换、下一首、上一首）",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"action": @{
                            @"type": @"string",
                            @"enum": @[@"play", @"pause", @"toggle", @"next", @"previous"],
                            @"description": @"播放控制动作"
                        }
                    },
                    @"required": @[@"action"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_timer",
                @"description": @"设置一个倒计时提醒（按秒/分钟倒数）",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"seconds": @{@"type": @"integer", @"description": @"倒计时秒数，例如 1 分钟为 60，5 分钟为 300"},
                        @"label": @{@"type": @"string", @"description": @"提醒事项名称，可选"}
                    },
                    @"required": @[@"seconds"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_alarm",
                @"description": @"设置指定时间点的闹钟，例如晚上6点20分或明天早上7点30分",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"hour": @{@"type": @"integer", @"description": @"24小时制的小时，0到23"},
                        @"minute": @{@"type": @"integer", @"description": @"分钟，0到59"},
                        @"label": @{@"type": @"string", @"description": @"闹钟标签，可选"}
                    },
                    @"required": @[@"hour", @"minute"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"write_note",
                @"description": @"记录一条备忘录/笔记到本地文件，并自动复制到系统剪贴板",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"content": @{@"type": @"string", @"description": @"要记录的备忘录内容"}
                    },
                    @"required": @[@"content"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"read_notes",
                @"description": @"读取之前保存的备忘录/笔记内容",
                @"parameters": @{@"type": @"object", @"properties": @{}}
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"clipboard_action",
                @"description": @"读取系统剪贴板内容，或将指定文本（或上一条AI回复）复制到剪贴板",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"action": @{@"type": @"string", @"enum": @[@"read", @"copy"], @"description": @"read 读取剪贴板，copy 复制到剪贴板"},
                        @"text": @{@"type": @"string", @"description": @"当 action 为 copy 时要复制的文字；若用户说复制刚才的回答可留空"}
                    },
                    @"required": @[@"action"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"lock_screen",
                @"description": @"立即锁定 iPhone 4s 屏幕并熄屏",
                @"parameters": @{@"type": @"object", @"properties": @{}}
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"switch_voice",
                @"description": @"切换 Siri 的语音播报方式或真人音色（如男声 Ethan、温柔女声 Cherry、知性女声 Serena、活力女声 Chelsie、或切换为 iOS 6 本机语音/静音）",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"mode": @{
                            @"type": @"string",
                            @"enum": @[@"ai", @"local", @"mute"],
                            @"description": @"ai 为真人 AI 语音，local 为 iOS 6 本机语音，mute 为仅文字静音"
                        },
                        @"voice": @{
                            @"type": @"string",
                            @"enum": @[@"Cherry", @"Ethan", @"Serena", @"Chelsie"],
                            @"description": @"当 mode 为 ai 时的音色：Cherry 温柔女声，Ethan 磁性男声，Serena 知性女声，Chelsie 活力女声"
                        }
                    },
                    @"required": @[@"mode"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"set_persona",
                @"description": @"切换 Siri 的角色扮演人设或说话风格，或者恢复默认人设",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"persona": @{
                            @"type": @"string",
                            @"description": @"角色或人设描述，例如：幽默东北大哥、毒舌吐槽大师、傲娇猫娘、温柔知心姐姐；若要恢复默认则传 default"
                        }
                    },
                    @"required": @[@"persona"]
                }
            }
        },
        @{
            @"type": @"function",
            @"function": @{
                @"name": @"make_phone_call",
                @"description": @"拨打指定电话号码",
                @"parameters": @{
                    @"type": @"object",
                    @"properties": @{
                        @"phone_number": @{@"type": @"string", @"description": @"要拨打的纯数字电话号码"}
                    },
                    @"required": @[@"phone_number"]
                }
            }
        }
    ];
}

+ (void)runOnMainSync:(void (^)(void))block {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

+ (NSString *)executeToolNamed:(NSString *)name argumentsJSON:(NSString *)argumentsJSON {
    NSDictionary *args = @{};
    if (argumentsJSON.length > 0) {
        NSData *d = [argumentsJSON dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            args = parsed;
        }
    }

    // Network-heavy vision tools run directly on background thread
    if ([name isEqualToString:@"take_photo_and_analyze"]) {
        return [self handleTakePhotoAndAnalyze:args];
    }
    if ([name isEqualToString:@"capture_screen_and_analyze"]) {
        return [self handleCaptureScreenAndAnalyze:args];
    }

    __block NSString *result = nil;
    [self runOnMainSync:^{
        @try {
            if ([name isEqualToString:@"set_flashlight"]) {
                result = [self handleFlashlight:args];
            } else if ([name isEqualToString:@"set_brightness"]) {
                result = [self handleBrightness:args];
            } else if ([name isEqualToString:@"set_volume"]) {
                result = [self handleVolume:args];
            } else if ([name isEqualToString:@"get_device_status"]) {
                result = [self handleDeviceStatus];
            } else if ([name isEqualToString:@"open_app"]) {
                result = [self handleOpenApp:args];
            } else if ([name isEqualToString:@"open_url"]) {
                result = [self handleOpenURL:args];
            } else if ([name isEqualToString:@"control_music"]) {
                result = [self handleControlMusic:args];
            } else if ([name isEqualToString:@"set_timer"]) {
                result = [self handleSetTimer:args];
            } else if ([name isEqualToString:@"set_alarm"]) {
                result = [self handleSetAlarm:args];
            } else if ([name isEqualToString:@"write_note"]) {
                result = [self handleWriteNote:args];
            } else if ([name isEqualToString:@"read_notes"]) {
                result = [self handleReadNotes];
            } else if ([name isEqualToString:@"clipboard_action"]) {
                result = [self handleClipboard:args];
            } else if ([name isEqualToString:@"lock_screen"]) {
                result = [self handleLockScreen];
            } else if ([name isEqualToString:@"switch_voice"]) {
                result = [self handleSwitchVoice:args];
            } else if ([name isEqualToString:@"set_persona"]) {
                result = [self handleSetPersona:args];
            } else if ([name isEqualToString:@"make_phone_call"]) {
                result = [self handlePhoneCall:args];
            } else {
                result = [NSString stringWithFormat:@"暂不支持操作：%@", name];
            }
        } @catch (NSException *ex) {
            result = [NSString stringWithFormat:@"执行操作失败：%@", ex.reason ?: @"未知错误"];
        }
    }];
    return result ?: @"操作已完成。";
}

#pragma mark - Vision Tools (Camera & Screen)

+ (NSString *)handleTakePhotoAndAnalyze:(NSDictionary *)args {
    NSString *question = [args[@"question"] isKindOfClass:[NSString class]] ? args[@"question"] : @"这是什么？";

    // Release torch session if active so camera isn't blocked
    [self runOnMainSync:^{
        if (sTorchSession) {
            [sTorchSession stopRunning];
            sTorchSession = nil;
        }
    }];

    AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (!camera) {
        return @"未能找到可用的后置摄像头。";
    }

    NSError *err = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:camera error:&err];
    if (!input) {
        return @"摄像头暂时被占用，无法拍照。";
    }

    AVCaptureSession *session = [[AVCaptureSession alloc] init];
    if ([session canSetSessionPreset:AVCaptureSessionPreset640x480]) {
        session.sessionPreset = AVCaptureSessionPreset640x480;
    } else {
        session.sessionPreset = AVCaptureSessionPresetMedium;
    }

    if ([session canAddInput:input]) {
        [session addInput:input];
    }

    AVCaptureStillImageOutput *stillOutput = [[AVCaptureStillImageOutput alloc] init];
    stillOutput.outputSettings = @{AVVideoCodecKey: AVVideoCodecJPEG};
    if ([session canAddOutput:stillOutput]) {
        [session addOutput:stillOutput];
    } else {
        return @"无法初始化拍照输出通道。";
    }

    [session startRunning];
    // Give iPhone 4s auto-exposure & auto-focus ~0.8s to stabilize
    [NSThread sleepForTimeInterval:0.8];

    AVCaptureConnection *videoConn = nil;
    for (AVCaptureConnection *conn in stillOutput.connections) {
        for (AVCaptureInputPort *port in conn.inputPorts) {
            if ([port.mediaType isEqualToString:AVMediaTypeVideo]) {
                videoConn = conn;
                break;
            }
        }
        if (videoConn) break;
    }

    if (!videoConn) {
        [session stopRunning];
        return @"未能建立摄像头连接。";
    }

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *capturedJPEG = nil;

    [stillOutput captureStillImageAsynchronouslyFromConnection:videoConn
                                             completionHandler:^(CMSampleBufferRef imageSampleBuffer, NSError *error) {
        if (imageSampleBuffer && !error) {
            NSData *rawJPEG = [AVCaptureStillImageOutput jpegStillImageNSDataRepresentation:imageSampleBuffer];
            if (rawJPEG) {
                UIImage *img = [UIImage imageWithData:rawJPEG];
                if (img) {
                    capturedJPEG = UIImageJPEGRepresentation(img, 0.65);
                } else {
                    capturedJPEG = rawJPEG;
                }
            }
        }
        dispatch_semaphore_signal(sem);
    }];

    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
    [session stopRunning];

    if (!capturedJPEG || capturedJPEG.length < 100) {
        return @"拍照失败，请重试。";
    }

    return [[OpenAIClient sharedClient] analyzeImageData:capturedJPEG prompt:question];
}

+ (NSString *)handleCaptureScreenAndAnalyze:(NSDictionary *)args {
    NSString *question = [args[@"question"] isKindOfClass:[NSString class]] ? args[@"question"] : @"请描述当前屏幕上的内容。";

    __block NSData *screenJPEG = nil;
    [self runOnMainSync:^{
        @try {
            typedef CGImageRef (*UIGetScreenImageFunc)(void);
            UIGetScreenImageFunc fn = (UIGetScreenImageFunc)dlsym(RTLD_DEFAULT, "UIGetScreenImage");
            UIImage *img = nil;
            if (fn) {
                CGImageRef cgImg = fn();
                if (cgImg) {
                    img = [UIImage imageWithCGImage:cgImg];
                    CGImageRelease(cgImg);
                }
            }
            if (!img) {
                typedef UIImage *(*UICreateScreenUIImageFunc)(void);
                UICreateScreenUIImageFunc fn2 = (UICreateScreenUIImageFunc)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
                if (fn2) {
                    img = fn2();
                }
            }
            if (img) {
                // Resize to 320x480 to upload fast on iPhone 4s
                CGSize targetSize = CGSizeMake(320, 480);
                UIGraphicsBeginImageContextWithOptions(targetSize, YES, 1.0);
                [img drawInRect:CGRectMake(0, 0, targetSize.width, targetSize.height)];
                UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
                screenJPEG = UIImageJPEGRepresentation(resized ?: img, 0.65);
            }
        } @catch (NSException *ex) {
            screenJPEG = nil;
        }
    }];

    if (!screenJPEG || screenJPEG.length < 100) {
        return @"截取当前屏幕失败。";
    }

    return [[OpenAIClient sharedClient] analyzeImageData:screenJPEG prompt:question];
}

#pragma mark - Device Control Tools

+ (NSString *)handleFlashlight:(NSDictionary *)args {
    BOOL on = [args[@"on"] boolValue];
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (!device || ![device hasTorch]) {
        return @"这台设备没有可用的闪光灯。";
    }
    NSError *err = nil;
    if (on) {
        if (!sTorchSession) {
            sTorchSession = [[AVCaptureSession alloc] init];
            AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&err];
            if (input && [sTorchSession canAddInput:input]) {
                [sTorchSession addInput:input];
            }
            [sTorchSession startRunning];
        }
        if ([device lockForConfiguration:&err]) {
            [device setTorchMode:AVCaptureTorchModeOn];
            [device unlockForConfiguration];
            return @"好的，已为你打开手电筒。";
        }
    } else {
        if ([device lockForConfiguration:&err]) {
            [device setTorchMode:AVCaptureTorchModeOff];
            [device unlockForConfiguration];
        }
        if (sTorchSession) {
            [sTorchSession stopRunning];
            sTorchSession = nil;
        }
        return @"好的，已关闭手电筒。";
    }
    return @"暂时无法控制手电筒，可能相机正在占用闪光灯。";
}

+ (NSString *)handleBrightness:(NSDictionary *)args {
    NSInteger level = [args[@"level"] integerValue];
    if (level < 0) level = 0;
    if (level > 100) level = 100;
    [[UIScreen mainScreen] setBrightness:(CGFloat)level / 100.0f];
    return [NSString stringWithFormat:@"已将屏幕亮度调整到 %ld%%。", (long)level];
}

+ (NSString *)handleVolume:(NSDictionary *)args {
    NSInteger level = [args[@"level"] integerValue];
    if (level < 0) level = 0;
    if (level > 100) level = 100;
    Class avSysCls = NSClassFromString(@"AVSystemController");
    if (avSysCls && [avSysCls respondsToSelector:@selector(sharedAVSystemController)]) {
        id ctrl = [avSysCls sharedAVSystemController];
        if ([ctrl respondsToSelector:@selector(setVolumeTo:forCategory:)]) {
            [ctrl setVolumeTo:(float)level / 100.0f forCategory:@"Audio/Video"];
            return [NSString stringWithFormat:@"已将音量调整到 %ld%%。", (long)level];
        }
    }
    return @"当前无法调节系统音量。";
}

+ (NSString *)handleDeviceStatus {
    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    float bat = dev.batteryLevel;
    int pct = bat >= 0 ? (int)roundf(bat * 100.0f) : -1;

    NSString *stateStr = @"";
    switch (dev.batteryState) {
        case UIDeviceBatteryStateCharging: stateStr = @"，正在充电"; break;
        case UIDeviceBatteryStateFull: stateStr = @"，已充满"; break;
        case UIDeviceBatteryStateUnplugged: stateStr = @"，未充电"; break;
        default: break;
    }

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"zh_CN"];
    fmt.dateFormat = @"yyyy年M月d日 EEEE HH:mm";
    NSString *timeStr = [fmt stringFromDate:[NSDate date]];

    int brightPct = (int)roundf([UIScreen mainScreen].brightness * 100.0f);
    if (pct >= 0) {
        return [NSString stringWithFormat:@"现在是%@。手机当前电量 %d%%%@，屏幕亮度 %d%%。", timeStr, pct, stateStr, brightPct];
    }
    return [NSString stringWithFormat:@"现在是%@，屏幕亮度 %d%%。", timeStr, brightPct];
}

+ (NSString *)handleOpenApp:(NSDictionary *)args {
    NSString *name = [args[@"app_name"] isKindOfClass:[NSString class]] ? args[@"app_name"] : @"";
    if (name.length == 0) {
        return @"请告诉我你想打开哪个应用。";
    }

    NSDictionary *knownApps = @{
        @"设置": @"com.apple.Preferences",
        @"settings": @"com.apple.Preferences",
        @"相机": @"com.apple.camera",
        @"camera": @"com.apple.camera",
        @"照片": @"com.apple.mobileslideshow",
        @"相册": @"com.apple.mobileslideshow",
        @"photos": @"com.apple.mobileslideshow",
        @"音乐": @"com.apple.Music",
        @"music": @"com.apple.Music",
        @"备忘录": @"com.apple.mobilenotes",
        @"notes": @"com.apple.mobilenotes",
        @"时钟": @"com.apple.mobiletimer",
        @"闹钟": @"com.apple.mobiletimer",
        @"天气": @"com.apple.weather",
        @"日历": @"com.apple.mobilecal",
        @"计算器": @"com.apple.calculator",
        @"短信": @"com.apple.MobileSMS",
        @"信息": @"com.apple.MobileSMS",
        @"电话": @"com.apple.mobilephone",
        @"通讯录": @"com.apple.MobileAddressBook",
        @"邮件": @"com.apple.mobilemail",
        @"safari": @"com.apple.mobilesafari",
        @"浏览器": @"com.apple.mobilesafari",
        @"地图": @"com.apple.Maps",
        @"视频": @"com.apple.videos",
        @"语音备忘录": @"com.apple.VoiceMemos",
        @"app store": @"com.apple.AppStore",
        @"应用商店": @"com.apple.AppStore",
        @"cydia": @"com.saurik.Cydia",
        @"微信": @"com.tencent.xin",
        @"qq": @"com.tencent.mqq"
    };

    NSString *lowerName = [name lowercaseString];
    NSString *targetBundleId = knownApps[lowerName];
    NSString *matchedDisplayName = name;

    if (!targetBundleId) {
        Class ctrlCls = NSClassFromString(@"SBApplicationController");
        if (ctrlCls && [ctrlCls respondsToSelector:@selector(sharedInstance)]) {
            id ctrl = [ctrlCls sharedInstance];
            if ([ctrl respondsToSelector:@selector(allApplications)]) {
                NSArray *apps = [ctrl allApplications];
                for (id app in apps) {
                    NSString *disp = [app respondsToSelector:@selector(displayName)] ? [app displayName] : nil;
                    NSString *bid = [app respondsToSelector:@selector(bundleIdentifier)] ? [app bundleIdentifier] : nil;
                    if (!bid) continue;
                    if ((disp && [[disp lowercaseString] rangeOfString:lowerName].location != NSNotFound) ||
                        [[bid lowercaseString] rangeOfString:lowerName].location != NSNotFound) {
                        targetBundleId = bid;
                        if (disp.length > 0) matchedDisplayName = disp;
                        break;
                    }
                }
            }
        }
    }

    if (!targetBundleId) {
        return [NSString stringWithFormat:@"没有在这台 4s 上找到名为「%@」的应用。", name];
    }

    UIApplication *springBoard = [UIApplication sharedApplication];
    if ([springBoard respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [springBoard launchApplicationWithIdentifier:targetBundleId suspended:NO];
        });
        return [NSString stringWithFormat:@"好的，正在为你打开%@。", matchedDisplayName];
    }
    return @"当前无法启动应用程序。";
}

+ (NSString *)handleOpenURL:(NSDictionary *)args {
    NSString *raw = [args[@"url"] isKindOfClass:[NSString class]] ? args[@"url"] : @"";
    if (raw.length == 0) {
        return @"请告诉我你想打开哪个网址。";
    }
    if (![raw hasPrefix:@"http://"] && ![raw hasPrefix:@"https://"]) {
        raw = [@"https://" stringByAppendingString:raw];
    }
    NSURL *url = [NSURL URLWithString:raw];
    if (!url) {
        return @"网址格式不正确。";
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[UIApplication sharedApplication] openURL:url];
    });
    return [NSString stringWithFormat:@"好的，正在用 Safari 打开 %@。", url.host ?: raw];
}

+ (NSString *)handleControlMusic:(NSDictionary *)args {
    NSString *action = [args[@"action"] isKindOfClass:[NSString class]] ? args[@"action"] : @"toggle";
    Class mediaCls = NSClassFromString(@"SBMediaController");
    if (!mediaCls || ![mediaCls respondsToSelector:@selector(sharedInstance)]) {
        return @"当前无法控制媒体播放。";
    }
    SBMediaController *mc = [mediaCls sharedInstance];
    if ([action isEqualToString:@"play"]) {
        if ([mc respondsToSelector:@selector(play)]) [mc play];
        return @"好的，开始播放音乐。";
    } else if ([action isEqualToString:@"pause"]) {
        if ([mc respondsToSelector:@selector(pause)]) [mc pause];
        return @"好的，已暂停播放。";
    } else if ([action isEqualToString:@"next"]) {
        if ([mc respondsToSelector:@selector(changeTrack:)]) [mc changeTrack:1];
        return @"好的，已切换到下一首。";
    } else if ([action isEqualToString:@"previous"]) {
        if ([mc respondsToSelector:@selector(changeTrack:)]) [mc changeTrack:-1];
        return @"好的，已切换到上一首。";
    } else {
        if ([mc respondsToSelector:@selector(togglePlayPause)]) [mc togglePlayPause];
        return @"好的，已切换音乐播放状态。";
    }
}

+ (NSString *)handleSetTimer:(NSDictionary *)args {
    NSInteger seconds = [args[@"seconds"] integerValue];
    if (seconds <= 0) {
        return @"请告诉我具体的倒计时时长。";
    }
    NSString *label = [args[@"label"] isKindOfClass:[NSString class]] ? args[@"label"] : @"倒计时";
    [[AISiriTimerManager sharedManager] scheduleTimerWithSeconds:seconds label:label];

    if (seconds >= 60 && seconds % 60 == 0) {
        return [NSString stringWithFormat:@"好的，已设置 %ld 分钟的%@。", (long)(seconds / 60), label];
    }
    return [NSString stringWithFormat:@"好的，已设置 %ld 秒的%@。", (long)seconds, label];
}

+ (NSString *)handleSetAlarm:(NSDictionary *)args {
    NSInteger hour = [args[@"hour"] integerValue];
    NSInteger minute = [args[@"minute"] integerValue];
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
        return @"闹钟时间不正确，请说具体几点几分。";
    }
    NSString *label = [args[@"label"] isKindOfClass:[NSString class]] && [args[@"label"] length] > 0
        ? args[@"label"]
        : [NSString stringWithFormat:@"%02ld:%02ld 闹钟", (long)hour, (long)minute];

    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDate *now = [NSDate date];
    NSDateComponents *comps = [cal components:(NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit) fromDate:now];
    comps.hour = hour;
    comps.minute = minute;
    comps.second = 0;

    NSDate *target = [cal dateFromComponents:comps];
    BOOL tomorrow = NO;
    if ([target timeIntervalSinceDate:now] <= 5.0) {
        target = [target dateByAddingTimeInterval:86400.0];
        tomorrow = YES;
    }

    NSInteger deltaSec = (NSInteger)[target timeIntervalSinceDate:now];
    [[AISiriTimerManager sharedManager] scheduleTimerWithSeconds:deltaSec label:label];

    return [NSString stringWithFormat:@"好的，已为你定好%@ %02ld:%02ld 的%@。",
            tomorrow ? @"明天" : @"今天", (long)hour, (long)minute, label];
}

+ (NSString *)handleWriteNote:(NSDictionary *)args {
    NSString *content = [args[@"content"] isKindOfClass:[NSString class]] ? args[@"content"] : @"";
    if (content.length == 0) {
        return @"请告诉我你想记录的内容。";
    }
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"MM-dd HH:mm";
    NSString *entry = [NSString stringWithFormat:@"[%@] %@\n", [fmt stringFromDate:[NSDate date]], content];

    NSString *existing = [NSString stringWithContentsOfFile:kAISiriNotesPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSString *updated = [existing stringByAppendingString:entry];
    [updated writeToFile:kAISiriNotesPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

    [UIPasteboard generalPasteboard].string = content;
    return [NSString stringWithFormat:@"好的，已记下「%@」，并同时复制到了剪贴板。", content];
}

+ (NSString *)handleReadNotes {
    NSString *existing = [NSString stringWithContentsOfFile:kAISiriNotesPath encoding:NSUTF8StringEncoding error:nil];
    if (existing.length == 0) {
        return @"你还没有保存过备忘录。";
    }
    NSArray *lines = [existing componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray *nonEmpty = [NSMutableArray array];
    for (NSString *l in lines) {
        if (l.length > 0) [nonEmpty addObject:l];
    }
    if (nonEmpty.count == 0) {
        return @"你还没有保存过备忘录。";
    }
    NSUInteger start = nonEmpty.count > 3 ? nonEmpty.count - 3 : 0;
    NSArray *recent = [nonEmpty subarrayWithRange:NSMakeRange(start, nonEmpty.count - start)];
    return [NSString stringWithFormat:@"你最近的备忘录有：%@", [recent componentsJoinedByString:@"；"]];
}

+ (NSString *)handleClipboard:(NSDictionary *)args {
    NSString *action = [args[@"action"] isKindOfClass:[NSString class]] ? args[@"action"] : @"read";
    if ([action isEqualToString:@"copy"]) {
        NSString *text = [args[@"text"] isKindOfClass:[NSString class]] ? args[@"text"] : @"";
        if (text.length == 0) {
            text = [OpenAIClient sharedClient].lastAssistantReply ?: @"";
        }
        if (text.length == 0) {
            return @"没有可复制的内容。";
        }
        [UIPasteboard generalPasteboard].string = text;
        return @"好的，已复制到系统剪贴板。";
    } else {
        NSString *clip = [UIPasteboard generalPasteboard].string;
        if (clip.length == 0) {
            return @"当前剪贴板是空的。";
        }
        return [NSString stringWithFormat:@"当前剪贴板内容是：%@", clip.length > 200 ? [clip substringToIndex:200] : clip];
    }
}

+ (NSString *)handleLockScreen {
    Class uaCls = NSClassFromString(@"SBUserAgent");
    if (uaCls && [uaCls respondsToSelector:@selector(sharedUserAgent)]) {
        SBUserAgent *ua = [uaCls sharedUserAgent];
        if ([ua respondsToSelector:@selector(lockAndDimDevice)]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [ua lockAndDimDevice];
            });
            return @"好的，正在为你锁屏。";
        }
    }
    return @"当前无法锁定屏幕。";
}

+ (NSString *)handleSwitchVoice:(NSDictionary *)args {
    NSString *mode = [args[@"mode"] isKindOfClass:[NSString class]] ? args[@"mode"] : @"ai";
    NSString *voice = [args[@"voice"] isKindOfClass:[NSString class]] ? args[@"voice"] : nil;
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];

    if ([mode isEqualToString:@"local"]) {
        [prefs updatePreferenceKey:@"ttsMode" value:@(AISiriTTSModeLocal)];
        return @"好的，已经切换回 iOS 6 本机语音引擎了。";
    } else if ([mode isEqualToString:@"mute"]) {
        [prefs updatePreferenceKey:@"ttsMode" value:@(AISiriTTSModeDisabled)];
        return @"好的，已切换为静音模式，接下来只显示文字不播报语音。";
    } else {
        [prefs updatePreferenceKey:@"ttsMode" value:@(AISiriTTSModeOpenAI)];
        if (voice.length > 0) {
            [prefs updatePreferenceKey:@"ttsVoice" value:voice];
        }
        NSString *curVoice = prefs.ttsVoice ?: @"Cherry";
        NSDictionary *voiceNames = @{
            @"Cherry": @"温柔女声 Cherry",
            @"Ethan": @"磁性男声 Ethan",
            @"Serena": @"知性女声 Serena",
            @"Chelsie": @"活力女声 Chelsie"
        };
        NSString *label = voiceNames[curVoice] ?: curVoice;
        return [NSString stringWithFormat:@"好的，已经为你切换成%@，现在听起来怎么样？", label];
    }
}

+ (NSString *)handleSetPersona:(NSDictionary *)args {
    NSString *persona = [args[@"persona"] isKindOfClass:[NSString class]] ? args[@"persona"] : @"default";
    AISiriPrefs *prefs = [AISiriPrefs sharedPrefs];

    if ([[persona lowercaseString] isEqualToString:@"default"] ||
        [persona rangeOfString:@"默认"].location != NSNotFound) {
        NSString *defPrompt = @"你是运行在 iPhone 4s (iOS 6) 上的 AI 强化版 Siri 助手，由千问大模型驱动。请用简洁、自然、适合语音朗读的中文直接回答问题，控制在2-3句话以内，不要使用 Markdown 符号。";
        [prefs updatePreferenceKey:@"systemPrompt" value:defPrompt];
        [[OpenAIClient sharedClient] resetConversation];
        return @"好的，已经恢复为默认的 AI Siri 人设。";
    }

    NSString *newPrompt = [NSString stringWithFormat:@"你现在完全扮演「%@」这个角色，运行在 iPhone 4s 上与用户语音聊天。请始终保持该角色的语气和性格特点，用简洁自然、适合语音朗读的中文回答，控制在2-3句话以内，不要使用 Markdown 符号。", persona];
    [prefs updatePreferenceKey:@"systemPrompt" value:newPrompt];
    [[OpenAIClient sharedClient] resetConversation];
    return [NSString stringWithFormat:@"好嘞！从现在起我就是「%@」了，有什么想聊的尽管说！", persona];
}

+ (NSString *)handlePhoneCall:(NSDictionary *)args {
    NSString *raw = [args[@"phone_number"] isKindOfClass:[NSString class]] ? args[@"phone_number"] : @"";
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789+*#"];
    NSString *cleaned = [[raw componentsSeparatedByCharactersInSet:[allowed invertedSet]] componentsJoinedByString:@""];
    if (cleaned.length == 0) {
        return @"没有识别到有效的电话号码。";
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"tel://%@", cleaned]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[UIApplication sharedApplication] openURL:url];
    });
    return [NSString stringWithFormat:@"好的，正在为你拨打 %@。", cleaned];
}

@end
