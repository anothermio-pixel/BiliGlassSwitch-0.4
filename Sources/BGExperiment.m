#import "BGExperiment.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <sys/file.h>
#include <string.h>

static NSString * const XPath=@"Library/Preferences/dd_core_data.plist";
static NSArray *XKeys(void){return @[@"adaptive_layout.ios_models",@"dd.adaptive_layout.enabled"];}
static id XFail(NSError **e,NSString *message){if(e)*e=[NSError errorWithDomain:@"BiliGlass.Experiment" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];return nil;}
static NSString *XHash(NSData *data){unsigned char h[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,h);NSMutableString *s=[NSMutableString string];for(NSUInteger i=0;i<sizeof(h);i++)[s appendFormat:@"%02x",h[i]];return s;}
static BOOL XChain(NSURL *root,NSString *relative,BOOL directory){
    struct stat st;if(lstat(root.path.fileSystemRepresentation,&st)||!S_ISDIR(st.st_mode))return NO;
    NSURL *at=root;NSArray *parts=relative.pathComponents;
    for(NSUInteger i=0;i<parts.count;i++){at=[at URLByAppendingPathComponent:parts[i]];if(lstat(at.path.fileSystemRepresentation,&st))return NO;if(i+1<parts.count||directory){if(!S_ISDIR(st.st_mode))return NO;}else if(!S_ISREG(st.st_mode))return NO;}
    return YES;
}
static NSData *XRead(NSURL *root,NSString *relative,NSError **e){
    if(!XChain(root,relative,NO))return XFail(e,@"配置文件缺失或路径不是普通文件，未写入。");
    NSURL *url=[root URLByAppendingPathComponent:relative];struct stat st;
    if(lstat(url.path.fileSystemRepresentation,&st)||st.st_size<1||st.st_size>4*1024*1024)return XFail(e,@"配置大小超出实验范围，未写入。");
    NSData *a=[NSData dataWithContentsOfURL:url options:NSDataReadingUncached error:e];
    NSData *b=[NSData dataWithContentsOfURL:url options:NSDataReadingUncached error:e];
    if(!a || ![a isEqual:b] || a.length>4*1024*1024)return XFail(e,@"配置正在变化，请稍后重试。");return a;
}
static NSMutableDictionary *XParse(NSData *bytes,NSMutableDictionary **document,NSError **e){
    id prefs=[NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListMutableContainersAndLeaves format:nil error:e];
    if(![prefs isKindOfClass:NSMutableDictionary.class]||![prefs[@"prod_data"] isKindOfClass:NSString.class]||![prefs[@"prod_version"] isKindOfClass:NSString.class])return XFail(e,@"尚未识别当前 DeviceDecision 偏好格式，未写入。");
    id doc=[NSJSONSerialization JSONObjectWithData:[prefs[@"prod_data"] dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:e];
    if(![doc isKindOfClass:NSMutableDictionary.class]||![doc[@"p"] isEqual:@"ios"]||![doc[@"v"] isKindOfClass:NSNumber.class]||![[doc[@"v"] stringValue] isEqual:prefs[@"prod_version"]]||![doc[@"list"] isKindOfClass:NSMutableArray.class]||[doc[@"list"] count]<1||[doc[@"list"] count]>20000)return XFail(e,@"配置格式或版本标记不一致，未写入。");
    NSMutableSet *names=[NSMutableSet set];
    for(id node in doc[@"list"]){if(![node isKindOfClass:NSDictionary.class]||![node[@"n"] isKindOfClass:NSString.class]||![node[@"n"] length]||[names containsObject:node[@"n"]])return XFail(e,@"配置节点格式异常或出现重名，未写入。");[names addObject:node[@"n"]];}
    *document=doc;return prefs;
}
static NSDictionary *XNode(NSDictionary *doc,NSString *key){for(NSDictionary *n in doc[@"list"])if([n[@"n"] isEqual:key])return n;return nil;}
static BOOL XModel(NSString *model){if(![model isKindOfClass:NSString.class]||model.length>80)return NO;NSRange r=[model rangeOfString:@"^iPhone[0-9]+,[0-9]+$" options:NSRegularExpressionSearch];return r.location==0 && r.length==model.length;}
static NSDictionary *XExpected(NSDictionary *before,NSString *key,NSString *model,NSError **e){
    if(before){for(NSString *field in before)if(![@[@"n",@"v",@"pv"] containsObject:field])return XFail(e,@"候选开关已有条件规则，实验不会覆盖该规则。");if([key isEqual:XKeys()[0]] && ![before[@"v"] isKindOfClass:NSString.class])return XFail(e,@"候选开关不是已识别的常量格式。");}
    NSMutableDictionary *result=before?[before mutableCopy]:[@{@"n":key} mutableCopy];
    if([key isEqual:XKeys()[0]]){
        NSString *value=before[@"v"]?:@"";
        NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:@"[A-Za-z]+[0-9]+,[0-9]+" options:0 error:nil];BOOL present=NO;
        for(NSTextCheckingResult *m in [regex matchesInString:value options:0 range:NSMakeRange(0,value.length)])if([[value substringWithRange:m.range] isEqual:model])present=YES;
        result[@"v"]=present?value:(value.length?[value stringByAppendingFormat:@"\n%@",model]:model);
    }else result[@"v"]=BGModeDefinition()[@"compatible"][@"ddRaw"];
    return result;
}
// 0.2.x wrote true. Recognize only that exact former profile, including the
// baseline metadata, so an upgrade can migrate without replacing its baseline.
static NSDictionary *XLegacy(NSDictionary *expected,NSString *key){
    if(![key isEqual:XKeys()[1]])return expected;
    NSMutableDictionary *legacy=[expected mutableCopy];legacy[@"v"]=@"true";return legacy;
}
static BOOL XSame(id a,id b){return a==b || [a isEqual:b];}
static void XSet(NSMutableDictionary *doc,NSString *key,NSDictionary *node){NSMutableArray *list=doc[@"list"];for(NSUInteger i=0;i<list.count;i++)if([list[i][@"n"] isEqual:key]){if(node)list[i]=node;else[list removeObjectAtIndex:i];return;}if(node)[list addObject:node];}
static NSDictionary *XResult(NSString *message,BOOL changed){return @{@"message":message,@"changed":@(changed),@"visualEffectVerified":@NO};}

static NSDictionary *XRun(NSURL *container,NSURL *backupRoot,NSString *model,BGExperimentOperation operation,NSError **e){
    if(operation<BGExperimentBackup || operation>BGExperimentRestore || !XModel(model))return XFail(e,@"无法识别操作或本机硬件标识，未写入。");
    NSData *current=XRead(container,XPath,e);if(!current)return nil;
    NSMutableDictionary *doc=nil,*prefs=XParse(current,&doc,e);if(!prefs)return nil;
    NSData *originalDocument=[NSJSONSerialization dataWithJSONObject:doc options:NSJSONWritingSortedKeys error:e];if(!originalDocument)return nil;
    NSString *identity=XHash([container.lastPathComponent dataUsingEncoding:NSUTF8StringEncoding]);
    NSURL *folder=[backupRoot URLByAppendingPathComponent:identity isDirectory:YES];
    NSString *relative=[identity stringByAppendingPathComponent:@"initial.plist"];
    NSURL *backup=[backupRoot URLByAppendingPathComponent:relative];
    if(operation==BGExperimentVerify){
        NSMutableArray *missing=[NSMutableArray array];NSDictionary *nodes=@{};
        // Verify effective candidate values, including exact regex model matches.
        for(NSString *key in XKeys()){
            NSDictionary *n=XNode(doc,key);NSDictionary *expected=XExpected(n,key,model,nil);
            if(!n || !expected || !XSame(n,expected))[missing addObject:key];
        }
        NSDictionary *dd=XNode(doc,XKeys()[1]),*ultra=XNode(doc,@"ios.adaptive_layout.is_iphone_ultra");
        BOOL modelOK=![missing containsObject:XKeys()[0]],ddOK=![missing containsObject:XKeys()[1]];
        NSString *actual=!dd?@"未配置":([XExpected(dd,XKeys()[1],model,nil) isKindOfClass:NSDictionary.class]?dd[@"v"]:@"条件规则或格式未识别");
        nodes=@{@"candidateCount":@2,@"differenceCount":@(missing.count),@"differences":missing,@"profile":@"tabbar-player-fallback-v1",@"hardwareModel":model,@"modelIncluded":@(modelOK),@"ddExpected":@"false",@"ddActual":actual,@"ddMatches":@(ddOK),@"ultraManaged":@NO,@"ultraPresent":@(ultra!=nil)};
        NSString *m=[NSString stringWithFormat:@"只读核对：%@。\n本机型号 %@：%@\ndd.adaptive_layout.enabled：期望 false；实际 %@\nios.adaptive_layout.is_iphone_ultra：%@，本工具不管理。\n此处仅核对导入工作副本；B站是否加载及界面结果需另外验证。",missing.count?@"目标配置存在差异":@"目标配置保留",model,modelOK?@"已在名单中":@"缺失或规则不匹配",actual,ultra?@"当前节点存在":@"当前节点不存在"];
        NSMutableArray *rows=[NSMutableArray array];
        for(NSString *key in XKeys()){ NSDictionary *n=XNode(doc,key); id raw=n[@"v"]; BOOL list=[key isEqual:XKeys()[0]]; id interpreted=NSNull.null; NSString *status=@"格式错误";
            if(!n)status=@"缺失"; else if([raw isKindOfClass:NSString.class]){if(list){NSMutableArray *a=[NSMutableArray array];NSRegularExpression *rx=[NSRegularExpression regularExpressionWithPattern:@"[A-Za-z]+[0-9]+,[0-9]+" options:0 error:nil];for(NSTextCheckingResult *hit in [rx matchesInString:raw options:0 range:NSMakeRange(0,[raw length])])[a addObject:[raw substringWithRange:hit.range]];interpreted=a;status=[a containsObject:model]?@"匹配":@"不匹配";}else if([raw isEqual:@"false"]||[raw isEqual:@"true"]){interpreted=@([raw isEqual:@"true"]);status=[raw isEqual:@"false"]?@"匹配":@"不匹配";}}
            else if([raw isKindOfClass:NSNumber.class]){interpreted=raw;status=@"不匹配（类型）";}
            [rows addObject:@{@"key":key,@"raw":raw?:NSNull.null,@"type":!raw?@"missing":([raw isKindOfClass:NSString.class]?@"string":@"JSON non-string"),@"interpreted":interpreted,@"status":status}];}
        NSMutableDictionary *r=[XResult(m,NO) mutableCopy];r[@"readback"]=rows;[r addEntriesFromDictionary:nodes];return r;
    }
    NSFileManager *fm=NSFileManager.defaultManager;struct stat st;
    BOOL exists=lstat(backup.path.fileSystemRepresentation,&st)==0;
    if(operation==BGExperimentRestore && !exists)return XFail(e,@"没有这个导入项目的首次备份，无法恢复。");
    if((operation==BGExperimentBackup || operation==BGExperimentApply) && !exists){
        // Refuse alternate stores until their live read path has been validated.
        NSURL *v2=[container URLByAppendingPathComponent:@"Library/Preferences/dd_core_data_v2.plist"];
        if(lstat(v2.path.fileSystemRepresentation,&st)==0)return XFail(e,@"检测到另一版配置存储，本实验暂不写入。");
        if(![fm createDirectoryAtURL:backupRoot withIntermediateDirectories:YES attributes:nil error:e]||!XChain(backupRoot,@"",YES))return XFail(e,@"无法创建独立备份目录。");
        if(![fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:e]||!XChain(backupRoot,identity,YES))return XFail(e,@"备份路径异常，未写入。");
        NSDictionary *record=@{@"schema":@2,@"sourceVersion":@"0.4.0",@"containerIdentity":identity,@"model":model,@"sourceSHA256":XHash(current),@"source":current,@"created":NSDate.date,@"managedKeys":XKeys()};
        NSData *bytes=[NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];if(!bytes)return nil;
        // O_EXCL guarantees that retries cannot overwrite a previous baseline.
        int fd=open(backup.path.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
        if(fd<0)return XFail(e,@"首次备份未能独占创建，未改动工作副本。请保留备份并重试。");
        NSUInteger done=0;BOOL ok=YES;
        while(done<bytes.length){ssize_t n=write(fd,(const char *)bytes.bytes+done,bytes.length-done);if(n<0 && errno==EINTR)continue;if(n<=0){ok=NO;break;}done+=(NSUInteger)n;}
        if(fsync(fd))ok=NO;if(close(fd))ok=NO;
        if(!ok)return XFail(e,@"首次备份写入未完成；已停止，未改动工作副本。请保留此备份供检查。");
    }
    NSData *saved=XRead(backupRoot,relative,e);if(!saved)return nil;
    id record=[NSPropertyListSerialization propertyListWithData:saved options:0 format:nil error:e];
    if(![record isKindOfClass:NSDictionary.class]||(![record[@"schema"] isEqual:@1] && ![record[@"schema"] isEqual:@2])||![record[@"containerIdentity"] isEqual:identity]||![record[@"model"] isEqual:model]||![record[@"managedKeys"] isEqual:XKeys()]||![record[@"source"] isKindOfClass:NSData.class]||![record[@"sourceSHA256"] isEqual:XHash(record[@"source"])])return XFail(e,@"首次备份校验失败，已停止。不会覆盖这份备份。");
    NSMutableDictionary *baseline=nil;if(!XParse(record[@"source"],&baseline,e))return nil;
    if(operation==BGExperimentBackup)return XResult(@"首次配置备份已保存并校验。再次点击不会覆盖；这是备份当时的状态。",NO);
    // Also check this when a baseline already exists.
    if(operation==BGExperimentApply){NSURL *v2=[container URLByAppendingPathComponent:@"Library/Preferences/dd_core_data_v2.plist"];if(lstat(v2.path.fileSystemRepresentation,&st)==0)return XFail(e,@"检测到另一版配置存储，本实验暂不写入。");}
    for(NSString *key in XKeys()){
        NSDictionary *before=XNode(baseline,key),*now=XNode(doc,key),*expected=XExpected(before,key,model,e);if(!expected)return nil;
        NSDictionary *legacy=[record[@"schema"] isEqual:@1]?XLegacy(expected,key):expected;
        if(operation==BGExperimentRestore){
            if(!XSame(now,before) && !XSame(now,expected) && !XSame(now,legacy))return XFail(e,[NSString stringWithFormat:@"受管节点冲突：%@；未写入。",key]);
            XSet(doc,key,before);
        }else{
            if(!XSame(now,before) && !XSame(now,expected) && !XSame(now,legacy))return XFail(e,[NSString stringWithFormat:@"受管节点冲突：%@；未写入。",key]);
            XSet(doc,key,expected);
        }
    }
    NSData *json=[NSJSONSerialization dataWithJSONObject:doc options:NSJSONWritingSortedKeys error:e];if(!json)return nil;
    if([json isEqual:originalDocument]){
        if(![XRead(container,XPath,e) isEqual:current])return XFail(e,@"幂等核对期间文件发生变化，未提交状态。");
        return XResult(@"受管节点已是目标状态；保留磁盘原始字节。",NO);
    }
    prefs[@"prod_data"]=[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSData *next=[NSPropertyListSerialization dataWithPropertyList:prefs format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];if(!next || next.length>4*1024*1024)return XFail(e,@"生成配置超出实验范围，未写入。");
    NSMutableDictionary *checked=nil;if(!XParse(next,&checked,e)||!XSame(checked,doc))return XFail(e,@"生成配置校验未通过，未写入。");
    // Full-file comparison immediately before replacement detects intervening updates.
    NSData *fresh=XRead(container,XPath,e);if(![fresh isEqual:current])return XFail(e,@"工作副本在操作期间变化，已停止；请核对冲突后重试。");
    NSURL *journal=[backupRoot URLByAppendingPathComponent:[identity stringByAppendingString:@".pending.plist"]];
    NSMutableDictionary *j=[[NSDictionary dictionaryWithContentsOfURL:journal] mutableCopy];
    if(j){j[@"after"]=next;NSData *jb=[NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];if(!jb || ![jb writeToURL:journal options:NSDataWritingAtomic error:e] || ![[NSData dataWithContentsOfURL:journal] isEqual:jb])return XFail(e,@"目标事务日志写入失败。");}
    if([next isEqual:current])return XResult(@"候选配置已是目标状态，无需写入。",NO);
    if(![next writeToURL:[container URLByAppendingPathComponent:XPath] options:NSDataWritingAtomic error:e])return nil;
    NSData *readback=XRead(container,XPath,e);if(![readback isEqual:next])return XFail(e,@"写入后的回读不一致。首次备份仍保留，请退出 B站后核对或恢复。");
    return XResult(operation==BGExperimentRestore?@"已合并恢复首次备份中的两个候选开关，并回读校验。其他配置保留；请导出文件。回读不证明 B站实际加载。":@"已写入并回读校验：本机型号保留在适配名单，dd.adaptive_layout.enabled=false。\nios.adaptive_layout.is_iphone_ultra 未改动。\n请冷启动 B站，分别检查底部玻璃和竖版视频；播放器完整回退尚待实测。",YES);
}


NSDictionary *BGModeDefinition(void){return @{@"version":@"0.4.0",@"compatible":@{@"keys":XKeys(),@"ddRaw":@"false"},@"optimizedEnabled":@NO,@"optimizedReason":@"尚未验证可独立恢复竖版布局的配置"};}

#ifdef BG_TESTING
void (^BGTransactionHook)(NSString *, NSURL *);
NSString *BGInjectedFailure;
#define XHOOK(stage) if(BGTransactionHook)BGTransactionHook(stage,container)
#define XFAULT(stage) [BGInjectedFailure isEqual:stage]
#else
#define XHOOK(stage)
#define XFAULT(stage) NO
#endif
NSURL *BGImportExperiment(NSData *data,NSURL *projectsRoot,NSString *model,NSError **e){
    NSMutableDictionary *doc=nil;
    if(!data || data.length>4*1024*1024 || !XModel(model) || !XParse(data,&doc,e))return XFail(e,@"导入配置或机型格式无效。");
    NSFileManager *fm=NSFileManager.defaultManager;
    if(![fm createDirectoryAtURL:projectsRoot withIntermediateDirectories:YES attributes:nil error:e] || !XChain(projectsRoot,@"",YES))return nil;
    NSString *projectID=NSUUID.UUID.UUIDString;
    NSURL *stage=[[projectsRoot URLByAppendingPathComponent:@".staging"] URLByAppendingPathComponent:projectID];
    NSURL *project=[projectsRoot URLByAppendingPathComponent:projectID];BOOL published=NO;
    @try {
        NSURL *prefs=[stage URLByAppendingPathComponent:@"Library/Preferences"];
        if(![fm createDirectoryAtURL:prefs withIntermediateDirectories:YES attributes:nil error:e])return nil;
        if(![data writeToURL:[stage URLByAppendingPathComponent:XPath] options:NSDataWritingAtomic error:e] || ![XRead(stage,XPath,e) isEqual:data])return nil;
        if(!XRun(stage,[stage URLByAppendingPathComponent:@"Backups"],model,BGExperimentBackup,e))return nil;
        NSDictionary *meta=@{@"projectID":projectID,@"identitySource":@"tool-generated-project-id",@"sourceVersion":@"0.4.0",@"importSHA256":XHash(data)};
        if(![meta writeToURL:[stage URLByAppendingPathComponent:@"project.plist"] atomically:YES])return XFail(e,@"项目身份落盘失败。");
        if(XFAULT(@"archive"))return XFail(e,@"注入项目归档失败；原项目未改动。");
        if(![fm moveItemAtURL:stage toURL:project error:e])return nil;
        published=YES;return project;
    } @finally {if(!published)[fm removeItemAtURL:stage error:nil];}
}
NSDictionary *BGRunExperiment(NSURL *container,NSURL *backupRoot,NSString *model,BGExperimentOperation operation,NSError **e){
    if(operation==BGExperimentOptimized)return XFail(e,BGModeDefinition()[@"optimizedReason"]);
    if(operation==BGExperimentBackup)return XRun(container,backupRoot,model,operation,e);
    if(operation==BGExperimentVerify){
        NSMutableDictionary *r=[XRun(container,backupRoot,model,operation,e) mutableCopy];if(!r)return nil;
        NSString *identity=XHash([container.lastPathComponent dataUsingEncoding:NSUTF8StringEncoding]);
        NSDictionary *state=[NSDictionary dictionaryWithContentsOfURL:[backupRoot URLByAppendingPathComponent:[identity stringByAppendingString:@".state.plist"]]];
        if([state[@"mode"] isEqual:@"restored"]){
            NSData *saved=XRead(backupRoot,[identity stringByAppendingPathComponent:@"initial.plist"],e);if(!saved)return nil;
            NSDictionary *record=[NSPropertyListSerialization propertyListWithData:saved options:0 format:nil error:e];
            if(![record isKindOfClass:NSDictionary.class]||![record[@"source"] isKindOfClass:NSData.class]||![record[@"containerIdentity"] isEqual:identity]||![record[@"model"] isEqual:model]||![record[@"managedKeys"] isEqual:XKeys()]||![record[@"sourceSHA256"] isEqual:XHash(record[@"source"])])return XFail(e,@"首次基线身份或内容校验失败，回读不创建新基线。");
            NSMutableDictionary *baseline=nil,*current=nil;
            if(!XParse(record[@"source"],&baseline,e) || !XParse(XRead(container,XPath,e),&current,e))return nil;
            NSMutableArray *rows=[NSMutableArray array],*differences=[NSMutableArray array];
            for(NSDictionary *row in r[@"readback"]){NSMutableDictionary *item=[row mutableCopy];NSString *key=row[@"key"];NSDictionary *target=XNode(baseline,key);BOOL matches=XSame(XNode(current,key),target);item[@"targetRaw"]=target[@"v"]?:NSNull.null;item[@"status"]=matches?@"匹配首次基线":@"不匹配首次基线";if(!matches)[differences addObject:key];[rows addObject:item];}
            r[@"readback"]=rows;r[@"differences"]=differences;r[@"differenceCount"]=@(differences.count);r[@"message"]=@"磁盘回读：逐键对比当前项目首次基线。回读不证明 B站实际加载。";r[@"profile"]=@"restored";
        }
        return r;
    }
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *identity=XHash([container.lastPathComponent dataUsingEncoding:NSUTF8StringEncoding]);
    if(![fm createDirectoryAtURL:backupRoot withIntermediateDirectories:YES attributes:nil error:e] || !XChain(backupRoot,@"",YES))return XFail(e,@"备份根目录异常。");
    NSURL *lockURL=[backupRoot URLByAppendingPathComponent:@"transaction.lock"];
    int fd=open(lockURL.path.fileSystemRepresentation,O_CREAT|O_RDWR|O_NOFOLLOW,0600);
    if(fd<0)return XFail(e,@"无法锁定事务目录。");
    if(flock(fd,LOCK_EX|LOCK_NB)){close(fd);return XFail(e,@"另一个事务正在执行。");}
    NSDictionary *result=nil;
    @try {
        NSURL *journal=[backupRoot URLByAppendingPathComponent:[identity stringByAppendingString:@".pending.plist"]];
        NSURL *stateURL=[backupRoot URLByAppendingPathComponent:[identity stringByAppendingString:@".state.plist"]];
        NSURL *file=[container URLByAppendingPathComponent:XPath];
        NSData *current=XRead(container,XPath,e);if(!current)return nil;
        NSData *pending=[NSData dataWithContentsOfURL:journal];
        if(pending){
            NSDictionary *j=[NSPropertyListSerialization propertyListWithData:pending options:0 format:nil error:e];
            if(![j isKindOfClass:NSDictionary.class]||![j[@"identity"] isEqual:identity]||![j[@"before"] isKindOfClass:NSData.class]||![j[@"state"] isKindOfClass:NSData.class]||(j[@"after"] && ![j[@"after"] isKindOfClass:NSData.class]))return XFail(e,@"未完成事务损坏，请保留现场。");
            // A crash after replacement is ambiguous: do not overwrite bytes that
            // might belong to another writer. Exact pre-image is safe to retry.
            if(![current isEqual:j[@"before"]]){
                if(![current isEqual:j[@"after"]])return XFail(e,@"发现未完成事务且文件已变化；保留现场，拒绝覆盖。");
                if(![j[@"before"] writeToURL:file options:NSDataWritingAtomic error:e])return nil;
                current=XRead(container,XPath,e);if(![current isEqual:j[@"before"]])return XFail(e,@"未完成事务回滚核对失败。");
            }
            NSData *oldState=j[@"state"];
            if(oldState.length){if(![oldState writeToURL:stateURL options:NSDataWritingAtomic error:e])return nil;}
            else if([fm fileExistsAtPath:stateURL.path] && ![fm removeItemAtURL:stateURL error:e])return nil;
            if(![fm removeItemAtURL:journal error:e])return nil;
        }
        // Establish and read back the immutable first baseline before a journal.
        if(operation==BGExperimentApply && !XRun(container,backupRoot,model,BGExperimentBackup,e))return nil;
        NSData *oldState=[NSData dataWithContentsOfURL:stateURL]?:NSData.data;
        NSDictionary *j=@{@"identity":identity,@"before":current,@"state":oldState,@"status":@"pending",@"version":@"0.4.0"};
        NSData *jb=[NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];
        if(!jb || ![jb writeToURL:journal options:NSDataWritingAtomic error:e] || ![[NSData dataWithContentsOfURL:journal] isEqual:jb])return XFail(e,@"事务日志落盘失败，未写入配置。");
        XHOOK(@"beforeWrite");
        if(XFAULT(@"write")){[fm removeItemAtURL:journal error:nil];return XFail(e,@"注入写入失败，文件与状态未改变。");}
        if(![XRead(container,XPath,e) isEqual:current])return XFail(e,@"写入前并发修改；保留现场。");
        result=XRun(container,backupRoot,model,operation,e);
        NSData *written=[NSDictionary dictionaryWithContentsOfURL:journal][@"after"]?:current;
        if(!result){if([XRead(container,XPath,nil) isEqual:current])[fm removeItemAtURL:journal error:nil];return nil;}
        XHOOK(@"beforeReadback");
        NSData *disk=XRead(container,XPath,nil);NSMutableDictionary *parsed=nil;
        BOOL valid=!XFAULT(@"readback") && [disk isEqual:written] && XParse(disk,&parsed,nil)!=nil;
        if(valid){
            NSDictionary *state=@{@"identity":identity,@"mode":operation==BGExperimentRestore?@"restored":@"enabled",@"version":@"0.4.0",@"sha256":XHash(disk)};
            NSData *sb=[NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];
            XHOOK(@"beforeState");
            valid=!XFAULT(@"state") && [XRead(container,XPath,nil) isEqual:written] && sb && [sb writeToURL:stateURL options:NSDataWritingAtomic error:e] && [[NSData dataWithContentsOfURL:stateURL] isEqual:sb];
        }
        if(!valid){
            if(![XRead(container,XPath,nil) isEqual:written])return XFail(e,@"回读冲突：第三方已修改文件，保留文件及 pending 现场。");
            if(![current writeToURL:file options:NSDataWritingAtomic error:e] || ![XRead(container,XPath,nil) isEqual:current])return XFail(e,@"回滚失败；首次基线和事务日志仍保留。");
            if(oldState.length){if(![oldState writeToURL:stateURL options:NSDataWritingAtomic error:e])return nil;}
            else if([fm fileExistsAtPath:stateURL.path] && ![fm removeItemAtURL:stateURL error:e])return nil;
            [fm removeItemAtURL:journal error:nil];return XFail(e,@"事务失败，已回滚本次文件与状态。");
        }
        if(![fm removeItemAtURL:journal error:e])return XResult(@"配置及模式状态已提交；事务日志清理失败，重试时将核对并恢复该事务。",YES);
        NSMutableDictionary *r=[result mutableCopy];r[@"readback"]=BGRunExperiment(container,backupRoot,model,BGExperimentVerify,nil)[@"readback"]?:@[];return r;
    } @finally {flock(fd,LOCK_UN);close(fd);}
}
