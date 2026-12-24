#import "AISiri6RootListController.h"

@implementation AISiri6RootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)respringDevice {
    system("killall -9 SpringBoard");
}

@end
