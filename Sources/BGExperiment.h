#import <Foundation/Foundation.h>
typedef NS_ENUM(NSInteger, BGExperimentOperation) {
    BGExperimentBackup, BGExperimentApply, BGExperimentVerify, BGExperimentRestore, BGExperimentOptimized
};
// Only the two native-tab-bar candidates in dd_core_data/prod_data are managed.
// Backup root belongs to this helper, never to the vendor container.
NSDictionary *BGRunExperiment(NSURL *container, NSURL *backupRoot, NSString *model,
                              BGExperimentOperation operation, NSError **error);

NSDictionary *BGModeDefinition(void);
NSURL *BGImportExperiment(NSData *data, NSURL *projectsRoot, NSString *model, NSError **error);
#ifdef BG_TESTING
extern void (^BGTransactionHook)(NSString *, NSURL *);
extern NSString *BGInjectedFailure;
#endif
