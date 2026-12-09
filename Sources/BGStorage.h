#import <Foundation/Foundation.h>
NSURL *BGChooseStorage(NSArray<NSString *> *groups, NSURL *(^openGroup)(NSString *), NSURL *fallback);
NSURL *BGOwnStorage(void);
