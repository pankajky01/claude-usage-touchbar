// Private AppKit API used to put a custom bar on the Touch Bar system-wide
// (the same approach MTMR and Pock use). Objective-C methods resolve at runtime,
// so nothing extra needs linking.
#import <AppKit/AppKit.h>

@interface NSTouchBar (UsageBarPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar
                         placement:(long long)placement
          systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)minimizeSystemModalTouchBar:(NSTouchBar *)touchBar;
@end

@interface NSTouchBarItem (UsageBarPrivate)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
@end
