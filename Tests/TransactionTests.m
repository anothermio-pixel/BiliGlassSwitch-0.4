#import <Foundation/Foundation.h>
#import "BGExperiment.h"
#import "BGStorage.h"
static NSUInteger checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);return 1;}}while(0)
static NSURL *File(NSURL *r){return [r URLByAppendingPathComponent:@"Library/Preferences/dd_core_data.plist"];}
static NSData *Fixture(id dd){NSMutableArray *nodes=[@[@{@"n":@"adaptive_layout.ios_models",@"v":@"iPhone18,1\n"},@{@"n":@"unmanaged",@"v":@17}] mutableCopy];if(dd)[nodes addObject:@{@"n":@"dd.adaptive_layout.enabled",@"v":dd}];NSDictionary *doc=@{@"p":@"ios",@"v":@42,@"list":nodes};NSString *json=[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:doc options:0 error:nil] encoding:NSUTF8StringEncoding];return [NSPropertyListSerialization dataWithPropertyList:@{@"prod_data":json,@"prod_version":@"42"} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];}
static BOOL Seed(NSURL *r,NSData *d){return [NSFileManager.defaultManager createDirectoryAtURL:[r URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil] && [d writeToURL:File(r) atomically:YES];}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==2);NSURL *root=[NSURL fileURLWithPath:@(argv[1])];NSURL *backup=[root URLByAppendingPathComponent:@"backups"];NSError *e=nil;NSString *model=@"iPhone19,2";
    CHECK(![BGModeDefinition()[@"optimizedEnabled"] boolValue]);
    NSURL *projects=[root URLByAppendingPathComponent:@"projects"];
    CHECK(BGImportExperiment([@"invalid" dataUsingEncoding:NSUTF8StringEncoding],projects,model,&e)==nil);
    NSURL *imported=BGImportExperiment(Fixture(@NO),projects,model,&e);CHECK(imported!=nil);
    NSURL *importBackup=[imported URLByAppendingPathComponent:@"Backups"];
    CHECK(BGRunExperiment(imported,importBackup,model,BGExperimentApply,&e)!=nil);
    NSData *importBefore=[NSData dataWithContentsOfURL:File(imported)];
    BGInjectedFailure=@"archive";CHECK(BGImportExperiment(Fixture(@YES),projects,model,&e)==nil);BGInjectedFailure=nil;
    CHECK([[NSData dataWithContentsOfURL:File(imported)] isEqual:importBefore]);
    CHECK([NSFileManager.defaultManager contentsOfDirectoryAtURL:projects includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil].count==1);
    CHECK(BGImportExperiment(Fixture(@YES),projects,model,&e)!=nil);
    CHECK(BGRunExperiment(imported,importBackup,model,BGExperimentRestore,&e)!=nil);
    for(NSString *path in [NSFileManager.defaultManager enumeratorAtPath:importBackup.path])if([path hasSuffix:@"initial.plist"]){
        NSURL *initial=[importBackup URLByAppendingPathComponent:path];NSData *saved=[NSData dataWithContentsOfURL:initial];
        CHECK([NSFileManager.defaultManager removeItemAtURL:initial error:nil]);CHECK(BGRunExperiment(imported,importBackup,model,BGExperimentVerify,&e)==nil);CHECK(![NSFileManager.defaultManager fileExistsAtPath:initial.path]);CHECK([saved writeToURL:initial atomically:YES]);break;
    }
    BGTransactionHook=^(NSString *stage,NSURL *r){if([stage isEqual:@"beforeReadback"])[NSException raise:@"SyntheticCrash" format:@"after replacement"];
    };
    BOOL crashed=NO;@try{BGRunExperiment(imported,importBackup,model,BGExperimentApply,&e);}@catch(NSException *exception){crashed=[exception.name isEqual:@"SyntheticCrash"];}
    BGTransactionHook=nil;CHECK(crashed);CHECK(BGRunExperiment(imported,importBackup,model,BGExperimentApply,&e)!=nil);
    for(id raw in @[@"false",@NO,@YES,NSNull.null]){
        NSURL *r=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString];CHECK(Seed(r,Fixture(raw==NSNull.null?nil:raw)));
        NSData *before=[NSData dataWithContentsOfURL:File(r)];CHECK(BGRunExperiment(r,backup,model,BGExperimentOptimized,&e)==nil);CHECK([[NSData dataWithContentsOfURL:File(r)] isEqual:before]);
        CHECK(BGRunExperiment(r,backup,model,BGExperimentApply,&e)!=nil);
        NSDictionary *read=BGRunExperiment(r,backup,model,BGExperimentVerify,&e);CHECK([read[@"readback"] count]==2);CHECK([read[@"readback"][1][@"raw"] isEqual:@"false"]);CHECK([read[@"readback"][1][@"type"] isEqual:@"string"]);CHECK([read[@"readback"][1][@"interpreted"] isEqual:@NO]);CHECK([read[@"readback"][0][@"interpreted"] containsObject:model]);
        printf("COMPATIBLE_READBACK %s\n",[[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:read[@"readback"] options:NSJSONWritingSortedKeys error:nil] encoding:NSUTF8StringEncoding] UTF8String]);
        NSData *applied=[NSData dataWithContentsOfURL:File(r)];CHECK(BGRunExperiment(r,backup,model,BGExperimentApply,&e)!=nil);CHECK([[NSData dataWithContentsOfURL:File(r)] isEqual:applied]);
        CHECK(BGRunExperiment(r,backup,model,BGExperimentRestore,&e)!=nil);
        NSDictionary *restoreRead=BGRunExperiment(r,backup,model,BGExperimentVerify,&e);CHECK([restoreRead[@"differenceCount"] isEqual:@0]);
        printf("RESTORED_READBACK %s\n",[[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:restoreRead[@"readback"] options:NSJSONWritingSortedKeys error:nil] encoding:NSUTF8StringEncoding] UTF8String]);
        NSDictionary *restored=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfURL:File(r)] options:0 format:nil error:nil];NSDictionary *original=[NSPropertyListSerialization propertyListWithData:before options:0 format:nil error:nil];
        CHECK([[NSJSONSerialization JSONObjectWithData:[restored[@"prod_data"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] isEqual:[NSJSONSerialization JSONObjectWithData:[original[@"prod_data"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]]);
        CHECK(BGRunExperiment(r,backup,model,BGExperimentApply,&e)!=nil);
    }
    // Independent identities do not mutate old enabled/restored/pending projects.
    for(NSString *status in @[@"enabled",@"restored",@"pending"]){
        NSURL *a=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString],*b=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString];CHECK(Seed(a,Fixture(@YES)));CHECK(BGRunExperiment(a,backup,model,BGExperimentApply,&e)!=nil);
        if([status isEqual:@"restored"])CHECK(BGRunExperiment(a,backup,model,BGExperimentRestore,&e)!=nil);
        if([status isEqual:@"pending"]){BGTransactionHook=^(NSString *stage,NSURL *r){if([stage isEqual:@"beforeWrite"])[Fixture(@"concurrent") writeToURL:File(r) atomically:YES];};CHECK(BGRunExperiment(a,backup,model,BGExperimentApply,&e)==nil);BGTransactionHook=nil;}
        NSData *old=[NSData dataWithContentsOfURL:File(a)];CHECK(Seed(b,Fixture(@NO)));CHECK(BGRunExperiment(b,backup,model,BGExperimentRestore,&e)==nil);
        BGTransactionHook=^(NSString *stage,NSURL *r){if([stage isEqual:@"beforeWrite"])[Fixture(@"external") writeToURL:File(r) atomically:YES];};CHECK(BGRunExperiment(b,backup,model,BGExperimentApply,&e)==nil);BGTransactionHook=nil;CHECK([[NSData dataWithContentsOfURL:File(a)] isEqual:old]);CHECK(BGRunExperiment(b,backup,model,BGExperimentApply,&e)==nil);
        // Restore the transaction's exact pre-image to permit a safe retry.
        CHECK([Fixture(@NO) writeToURL:File(b) atomically:YES]);CHECK(BGRunExperiment(b,backup,model,BGExperimentApply,&e)!=nil);CHECK([[NSData dataWithContentsOfURL:File(a)] isEqual:old]);
    }
    NSURL *r=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString];CHECK(Seed(r,Fixture(@NO)));
    BGTransactionHook=^(NSString *stage,NSURL *at){if([stage isEqual:@"beforeReadback"])[Fixture(@"third-party") writeToURL:File(at) atomically:YES];};CHECK(BGRunExperiment(r,backup,model,BGExperimentApply,&e)==nil);BGTransactionHook=nil;CHECK([[NSData dataWithContentsOfURL:File(r)] isEqual:Fixture(@"third-party")]);CHECK(BGRunExperiment(r,backup,model,BGExperimentApply,&e)==nil);
    for(NSString *fault in @[@"write",@"readback",@"state"]){
        NSURL *at=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString];CHECK(Seed(at,Fixture(@YES)));CHECK(BGRunExperiment(at,backup,model,BGExperimentApply,&e)!=nil);CHECK(BGRunExperiment(at,backup,model,BGExperimentRestore,&e)!=nil);
        NSData *before=[NSData dataWithContentsOfURL:File(at)];NSMutableDictionary *snap=[NSMutableDictionary dictionary];
        for(NSString *path in [NSFileManager.defaultManager enumeratorAtPath:backup.path])if([path hasSuffix:@"initial.plist"] || [path hasSuffix:@".state.plist"])snap[path]=[NSData dataWithContentsOfURL:[backup URLByAppendingPathComponent:path]];
        BGInjectedFailure=fault;CHECK(BGRunExperiment(at,backup,model,BGExperimentApply,&e)==nil);BGInjectedFailure=nil;CHECK([[NSData dataWithContentsOfURL:File(at)] isEqual:before]);
        for(NSString *path in snap)CHECK([[NSData dataWithContentsOfURL:[backup URLByAppendingPathComponent:path]] isEqual:snap[path]]);
        CHECK(BGRunExperiment(at,backup,model,BGExperimentApply,&e)!=nil);
    }
    NSURL *fallback=[root URLByAppendingPathComponent:@"own"],*custom=[root URLByAppendingPathComponent:@"custom"],*fixed=[root URLByAppendingPathComponent:@"fixed"];
    NSURL *(^opener)(NSString *)=^NSURL *(NSString *g){return [g isEqual:@"custom"]?custom:([g isEqual:@"group.dev.biliglass.switch"]?fixed:nil);};
    CHECK([BGChooseStorage(@[@"custom",@"group.dev.biliglass.switch"],opener,fallback) isEqual:fixed]);CHECK([BGChooseStorage(@[@"unavailable",@"custom"],opener,fallback) isEqual:custom]);CHECK([BGChooseStorage(@[@"unavailable"],opener,fallback) isEqual:fallback]);CHECK([BGChooseStorage(@[],opener,fallback) isEqual:fallback]);
    printf("PASS: %lu transaction, identity, raw-type, mode-admission and storage assertions\n",(unsigned long)checks);
}return 0;}
