#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "BGExperiment.h"
#import "BGStorage.h"
#include <sys/utsname.h>

@interface BGController : UIViewController <UIDocumentPickerDelegate>
@property NSURL *store;
@property NSURL *project;
@property UITextView *output;
@end
@implementation BGController
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"BiliGlassSwitch 0.4";self.view.backgroundColor=UIColor.systemBackgroundColor;self.store=BGOwnStorage();
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=10;stack.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],[stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],[stack.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12]]];
    NSArray *titles=@[@"导入配置（新项目）",@"0.3 兼容版",@"优化版（未验证）",@"恢复默认",@"逐键磁盘回读",@"导出工作副本",@"备份与项目"];
    NSArray *actions=@[NSStringFromSelector(@selector(importFile)),NSStringFromSelector(@selector(apply)),NSStringFromSelector(@selector(optimized)),NSStringFromSelector(@selector(restore)),NSStringFromSelector(@selector(verify)),NSStringFromSelector(@selector(exportFile)),NSStringFromSelector(@selector(backups))];
    for(NSUInteger i=0;i<titles.count;i++){UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:titles[i] forState:UIControlStateNormal];[b addTarget:self action:NSSelectorFromString(actions[i]) forControlEvents:UIControlEventTouchUpInside];if(i==2)b.enabled=[BGModeDefinition()[@"optimizedEnabled"] boolValue];[stack addArrangedSubview:b];}
    self.output=[UITextView new];self.output.editable=NO;self.output.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];[stack addArrangedSubview:self.output];
    self.output.text=[NSString stringWithFormat:@"%@\n导入文件仅在本工具容器中编辑。每次导入创建独立项目 ID；没有已验证的安装标识。旧项目及首次基线保留，可从备份页查看。导出回读不能证明 B站加载或界面效果。",BGModeDefinition()[@"optimizedReason"]];
}
- (void)importFile {[self presentViewController:[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePropertyList,UTTypeData] asCopy:YES] animated:YES completion:nil];}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *input=urls.firstObject;BOOL scoped=[input startAccessingSecurityScopedResource];NSError *e=nil;NSData *data=[NSData dataWithContentsOfURL:input options:NSDataReadingUncached error:&e];if(scoped)[input stopAccessingSecurityScopedResource];
    if(!data || data.length>4*1024*1024){self.output.text=e.localizedDescription?:@"导入文件过大";return;}
    struct utsname u;uname(&u);NSURL *project=BGImportExperiment(data,self.store,@(u.machine),&e);
    if(!project){self.output.text=e.localizedDescription;return;}
    self.project=project;[self verify];
}
- (void)run:(BGExperimentOperation)op {
    if(!self.project){self.output.text=@"请导入文件或从备份页选择原项目。";return;}
    NSError *e=nil;struct utsname u;uname(&u);NSDictionary *r=BGRunExperiment(self.project,[self.project URLByAppendingPathComponent:@"Backups"],@(u.machine),op,&e);
    NSData *json=r?[NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingPrettyPrinted error:nil]:nil;
    self.output.text=[NSString stringWithFormat:@"身份来源：工具项目 ID\n%@\n%@",self.project.lastPathComponent,json?[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding]:e.localizedDescription];
}
- (void)apply {[self run:BGExperimentApply];}
- (void)optimized {[self run:BGExperimentOptimized];}
- (void)restore {[self run:BGExperimentRestore];}
- (void)verify {[self run:BGExperimentVerify];}
- (void)exportFile {
    if(!self.project)return;
    NSURL *file=[self.project URLByAppendingPathComponent:@"Library/Preferences/dd_core_data.plist"];
    [self presentViewController:[[UIDocumentPickerViewController alloc]initForExportingURLs:@[file] asCopy:YES] animated:YES completion:nil];
}
- (void)backups {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"独立项目与首次备份" message:@"每个项目仅能恢复自己的基线；选择旧项目可查看、回读和导出。" preferredStyle:UIAlertControllerStyleActionSheet];
    for(NSURL *u in [NSFileManager.defaultManager contentsOfDirectoryAtURL:self.store includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]){
        if(![NSFileManager.defaultManager fileExistsAtPath:[[u URLByAppendingPathComponent:@"Library/Preferences/dd_core_data.plist"] path]])continue;
        [a addAction:[UIAlertAction actionWithTitle:u.lastPathComponent style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){self.project=u;[self showBaseline];}]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)showBaseline {
    NSURL *backup=[self.project URLByAppendingPathComponent:@"Backups"];
    for(NSString *name in [NSFileManager.defaultManager enumeratorAtPath:backup.path])if([name hasSuffix:@"initial.plist"]){
        NSDictionary *record=[NSDictionary dictionaryWithContentsOfURL:[backup URLByAppendingPathComponent:name]];
        NSData *data=record[@"source"];NSDictionary *prefs=data?[NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil]:nil;
        self.output.text=[NSString stringWithFormat:@"已选择项目 %@\n身份来源：工具项目 ID\n首次基线 SHA-256：%@\n原始 prod_data：\n%@\n\n上方操作仅针对此项目。",self.project.lastPathComponent,record[@"sourceSHA256"]?:@"损坏",prefs[@"prod_data"]?:@"基线无法解析"];return;
    }
    self.output.text=@"该项目暂无可读首次基线。";
}
@end
@interface BGApp : UIResponder <UIApplicationDelegate>
@property UIWindow *window;
@end
@implementation BGApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];self.window.rootViewController=[[UINavigationController alloc]initWithRootViewController:[BGController new]];[self.window makeKeyAndVisible];return YES;}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(BGApp.class));}}
