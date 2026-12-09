#import "BGStorage.h"
#include <dlfcn.h>
NSURL *BGChooseStorage(NSArray<NSString *> *groups, NSURL *(^openGroup)(NSString *), NSURL *fallback){
    for(NSString *g in groups)if([g isEqual:@"group.dev.biliglass.switch"]){NSURL *u=openGroup(g);if(u)return u;}
    for(NSString *g in groups){NSURL *u=openGroup(g);if(u)return u;}
    return fallback;
}
NSURL *BGOwnStorage(void){
    // Inspect only this process's signed entitlements. No other app lookup.
    typedef CFTypeRef (*Create)(CFAllocatorRef);
    typedef CFTypeRef (*Copy)(CFTypeRef,CFStringRef,CFErrorRef *);
    Create create=(Create)dlsym(RTLD_DEFAULT,"SecTaskCreateFromSelf");
    Copy copy=(Copy)dlsym(RTLD_DEFAULT,"SecTaskCopyValueForEntitlement");
    NSArray *groups=@[];
    if(create && copy){CFTypeRef task=create(NULL);if(task){id value=CFBridgingRelease(copy(task,CFSTR("com.apple.security.application-groups"),NULL));if([value isKindOfClass:NSArray.class])groups=value;CFRelease(task);}}
    NSURL *fallback=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *base=BGChooseStorage(groups,^NSURL *(NSString *g){if(![g isKindOfClass:NSString.class])return nil;NSURL *u=[NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:g];BOOL dir=NO;return u && [NSFileManager.defaultManager fileExistsAtPath:u.path isDirectory:&dir] && dir && [NSFileManager.defaultManager isWritableFileAtPath:u.path]?u:nil;},fallback);
    return [base URLByAppendingPathComponent:@"BiliGlassSwitchProjects" isDirectory:YES];
}
