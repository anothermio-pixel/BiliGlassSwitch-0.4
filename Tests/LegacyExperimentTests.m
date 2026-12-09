#import <Foundation/Foundation.h>
#import "BGExperiment.h"
#include <unistd.h>
static NSUInteger checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);return 1;}}while(0)
static NSURL *Config(NSURL *root){return [root URLByAppendingPathComponent:@"Library/Preferences/dd_core_data.plist"];}
static NSMutableDictionary *ReadPrefs(NSURL *root){return [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfURL:Config(root)] options:NSPropertyListMutableContainersAndLeaves format:nil error:nil];}
static NSMutableDictionary *Doc(NSDictionary *prefs){return [NSJSONSerialization JSONObjectWithData:[prefs[@"prod_data"] dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:nil];}
static BOOL Save(NSURL *root,NSMutableDictionary *prefs,NSDictionary *doc){prefs[@"prod_data"]=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:doc options:0 error:nil] encoding:NSUTF8StringEncoding];return [[NSPropertyListSerialization dataWithPropertyList:prefs format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToURL:Config(root) atomically:YES];}
static NSDictionary *Node(NSDictionary *doc,NSString *key){for(NSDictionary *n in doc[@"list"])if([n[@"n"] isEqual:key])return n;return nil;}
static NSArray *Backups(NSURL *root){NSMutableArray *files=[NSMutableArray array];for(NSString *p in [NSFileManager.defaultManager enumeratorAtPath:root.path])if([p hasSuffix:@"initial.plist"])[files addObject:[root URLByAppendingPathComponent:p]];return files;}
int main(int argc,char **argv){@autoreleasepool {
    CHECK(argc==2);NSFileManager *fm=NSFileManager.defaultManager;NSURL *root=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*backup=[root URLByAppendingPathComponent:@"helper-backups"];
    CHECK([fm createDirectoryAtURL:[root URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil]);
    NSMutableDictionary *initial=[@{@"p":@"ios",@"v":@42,@"list":@[@{@"n":@"unrelated",@"v":@"keep-me"}],@"props":@[@{@"synthetic":@"unchanged"}],@"tracks":@[]} mutableCopy];
    NSMutableDictionary *prefs=[@{@"prod_version":@"42",@"prod_save_cnt":@"17",@"unrelated-preference":@"preserve"} mutableCopy];CHECK(Save(root,prefs,initial));
    NSData *original=[NSData dataWithContentsOfURL:Config(root)];NSError *e=nil;NSString *model=@"iPhone19,2";
    NSDictionary *r=BGRunExperiment(root,backup,model,BGExperimentVerify,&e);CHECK(r!=nil);CHECK([r[@"differenceCount"] isEqual:@2]);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:original]);CHECK(Backups(backup).count==0);
    CHECK(BGRunExperiment(root,backup,@"iPhone19,2\n",BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:original]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentRestore,&e)==nil);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentBackup,&e)!=nil);CHECK(Backups(backup).count==1);
    NSURL *saved=Backups(backup).firstObject;NSData *immutable=[NSData dataWithContentsOfURL:saved];CHECK(immutable.length>0);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)!=nil);CHECK([[NSData dataWithContentsOfURL:saved] isEqual:immutable]);
    prefs=ReadPrefs(root);NSMutableDictionary *doc=Doc(prefs);CHECK([doc[@"list"] count]==3);
    CHECK([Node(doc,@"adaptive_layout.ios_models")[@"v"] isEqual:model]);CHECK([Node(doc,@"dd.adaptive_layout.enabled")[@"v"] isEqual:@"false"]);
    CHECK([Node(doc,@"unrelated")[@"v"] isEqual:@"keep-me"]);CHECK([doc[@"props"] isEqual:initial[@"props"]]);CHECK([doc[@"tracks"] isEqual:initial[@"tracks"]]);CHECK([prefs[@"prod_version"] isEqual:@"42"]);CHECK([prefs[@"prod_save_cnt"] isEqual:@"17"]);CHECK([prefs[@"unrelated-preference"] isEqual:@"preserve"]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentBackup,&e)!=nil);CHECK([[NSData dataWithContentsOfURL:saved] isEqual:immutable]);
    r=BGRunExperiment(root,backup,model,BGExperimentVerify,&e);CHECK([r[@"differenceCount"] isEqual:@0]);
    CHECK([r[@"ddActual"] isEqual:@"false"]);CHECK([r[@"ddExpected"] isEqual:@"false"]);CHECK([r[@"ddMatches"] boolValue]);CHECK([r[@"modelIncluded"] boolValue]);CHECK(![r[@"ultraManaged"] boolValue]);CHECK(![r[@"changed"] boolValue]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)!=nil);CHECK([Doc(ReadPrefs(root))[@"list"] count]==3);
    // A server update to unrelated data survives merge restore.
    prefs=ReadPrefs(root);doc=Doc(prefs);prefs[@"prod_version"]=@"43";doc[@"v"]=@43;[doc[@"list"] addObject:@{@"n":@"server-new",@"v":@"keep-new"}];CHECK(Save(root,prefs,doc));
    CHECK(BGRunExperiment(root,backup,model,BGExperimentRestore,&e)!=nil);prefs=ReadPrefs(root);doc=Doc(prefs);
    CHECK(Node(doc,@"adaptive_layout.ios_models")==nil);CHECK(Node(doc,@"dd.adaptive_layout.enabled")==nil);CHECK([Node(doc,@"server-new")[@"v"] isEqual:@"keep-new"]);CHECK([prefs[@"prod_version"] isEqual:@"43"]);CHECK([doc[@"v"] isEqual:@43]);CHECK([[NSData dataWithContentsOfURL:saved] isEqual:immutable]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentRestore,&e)!=nil);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)!=nil);
    // Restore refuses changed candidate rules without changing any bytes.
    prefs=ReadPrefs(root);doc=Doc(prefs);for(NSMutableDictionary *n in doc[@"list"])if([n[@"n"] isEqual:@"dd.adaptive_layout.enabled"])n[@"v"]=@"server-conflict";CHECK(Save(root,prefs,doc));NSData *conflict=[NSData dataWithContentsOfURL:Config(root)];
    CHECK(BGRunExperiment(root,backup,model,BGExperimentRestore,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:conflict]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:conflict]);
    // Corruption never replaces the immutable baseline or vendor data.
    CHECK([@"broken-backup" writeToURL:saved atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:conflict]);
    CHECK([immutable writeToURL:saved atomically:YES]);
    // Alternate storage and duplicate nodes are blocked before vendor writes.
    NSURL *v2=[root URLByAppendingPathComponent:@"Library/Preferences/dd_core_data_v2.plist"];CHECK([@"{}" writeToURL:v2 atomically:YES encoding:NSUTF8StringEncoding error:nil]);CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:conflict]);CHECK([fm removeItemAtURL:v2 error:nil]);
    prefs=ReadPrefs(root);doc=Doc(prefs);[doc[@"list"] addObject:doc[@"list"][0]];CHECK(Save(root,prefs,doc));NSData *duplicates=[NSData dataWithContentsOfURL:Config(root)];CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(root)] isEqual:duplicates]);
    CHECK([original writeToURL:Config(root) atomically:YES]);CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)!=nil);
    // A target-file symlink cannot be read or replaced.
    CHECK([fm removeItemAtURL:Config(root) error:nil]);NSURL *outside=[root URLByAppendingPathComponent:@"outside.plist"];CHECK([original writeToURL:outside atomically:YES]);CHECK(symlink(outside.path.fileSystemRepresentation,Config(root).path.fileSystemRepresentation)==0);CHECK(BGRunExperiment(root,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:outside] isEqual:original]);CHECK([fm removeItemAtURL:Config(root) error:nil]);CHECK([original writeToURL:Config(root) atomically:YES]);
    // A separate installation must never restore this installation's backup.
    NSURL *other=[root URLByAppendingPathComponent:@"another-installation"];CHECK([fm createDirectoryAtURL:[other URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil]);CHECK([original writeToURL:Config(other) atomically:YES]);CHECK(BGRunExperiment(other,backup,model,BGExperimentRestore,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(other)] isEqual:original]);
    // Existing constant candidates retain prior models and metadata, and restore
    // their complete original nodes rather than forcing both switches off.
    NSURL *existing=[root URLByAppendingPathComponent:@"existing-candidates"];
    CHECK([fm createDirectoryAtURL:[existing URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil]);
    NSDictionary *oldModel=@{@"n":@"adaptive_layout.ios_models",@"v":@"iPhone19,4",@"pv":@99};
    NSDictionary *oldBool=@{@"n":@"dd.adaptive_layout.enabled",@"v":@"false",@"pv":@77};
    NSMutableDictionary *existingDoc=[@{@"p":@"ios",@"v":@42,@"list":@[oldModel,oldBool]} mutableCopy];
    NSMutableDictionary *existingPrefs=[@{@"prod_version":@"42",@"prod_save_cnt":@"1"} mutableCopy];CHECK(Save(existing,existingPrefs,existingDoc));
    CHECK(BGRunExperiment(existing,backup,model,BGExperimentApply,&e)!=nil);NSMutableDictionary *applied=Doc(ReadPrefs(existing));
    CHECK([Node(applied,@"adaptive_layout.ios_models")[@"v"] isEqual:@"iPhone19,4\niPhone19,2"]);
    CHECK([Node(applied,@"adaptive_layout.ios_models")[@"pv"] isEqual:@99]);CHECK([Node(applied,@"dd.adaptive_layout.enabled")[@"pv"] isEqual:@77]);
    CHECK(BGRunExperiment(existing,backup,model,BGExperimentApply,&e)!=nil);CHECK([BGRunExperiment(existing,backup,model,BGExperimentVerify,&e)[@"differenceCount"] isEqual:@0]);
    CHECK(BGRunExperiment(existing,backup,model,BGExperimentRestore,&e)!=nil);applied=Doc(ReadPrefs(existing));CHECK([Node(applied,@"adaptive_layout.ios_models") isEqual:oldModel]);CHECK([Node(applied,@"dd.adaptive_layout.enabled") isEqual:oldBool]);
    NSURL *rules=[root URLByAppendingPathComponent:@"conditional-candidates"];
    CHECK([fm createDirectoryAtURL:[rules URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil]);
    NSMutableDictionary *ruleDoc=[@{@"p":@"ios",@"v":@42,@"list":@[@{@"n":@"adaptive_layout.ios_models",@"o":@"if",@"l":@{@"v":@"synthetic"}}]} mutableCopy];CHECK(Save(rules,existingPrefs,ruleDoc));NSData *ruleBytes=[NSData dataWithContentsOfURL:Config(rules)];
    CHECK(BGRunExperiment(rules,backup,model,BGExperimentApply,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(rules)] isEqual:ruleBytes]);
    CHECK([BGRunExperiment(rules,backup,model,BGExperimentVerify,&e)[@"differenceCount"] isEqual:@2]);
    // Migrate an exact 0.2.x true profile without overwriting the first baseline.
    NSURL *upgrade=[root URLByAppendingPathComponent:@"upgrade-02"];
    CHECK([fm createDirectoryAtURL:[upgrade URLByAppendingPathComponent:@"Library/Preferences"] withIntermediateDirectories:YES attributes:nil error:nil]);
    NSDictionary *ultra=@{@"n":@"ios.adaptive_layout.is_iphone_ultra",@"v":@"original",@"pv":@123,@"o":@"synthetic-rule"};
    NSMutableDictionary *upgradeDoc=[@{@"p":@"ios",@"v":@42,@"list":@[oldModel,oldBool,ultra]} mutableCopy];
    CHECK(Save(upgrade,existingPrefs,upgradeDoc));CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentBackup,&e)!=nil);
    // Explicit schema-1 fixture identifies the historical 0.2/0.3 record format.
    for(NSURL *u in Backups(backup)){NSMutableDictionary *r=[[NSDictionary dictionaryWithContentsOfURL:u] mutableCopy];r[@"schema"]=@1;[r removeObjectForKey:@"sourceVersion"];CHECK([r writeToURL:u atomically:YES]);}
    NSArray *beforeUpgradeBackups=Backups(backup);NSMutableDictionary *hashes=[NSMutableDictionary dictionary];for(NSURL *u in beforeUpgradeBackups)hashes[u.path]=[NSData dataWithContentsOfURL:u];
    NSMutableDictionary *upgradePrefs=ReadPrefs(upgrade);upgradeDoc=Doc(upgradePrefs);
    for(NSMutableDictionary *n in upgradeDoc[@"list"]){if([n[@"n"] isEqual:@"adaptive_layout.ios_models"])n[@"v"]=@"iPhone19,4\niPhone19,2";if([n[@"n"] isEqual:@"dd.adaptive_layout.enabled"])n[@"v"]=@"true";}
    CHECK(Save(upgrade,upgradePrefs,upgradeDoc));NSData *oldApplied=[NSData dataWithContentsOfURL:Config(upgrade)];
    r=BGRunExperiment(upgrade,backup,model,BGExperimentVerify,&e);CHECK([r[@"differenceCount"] isEqual:@1]);CHECK([r[@"ddActual"] isEqual:@"true"]);CHECK(![r[@"ddMatches"] boolValue]);CHECK([[NSData dataWithContentsOfURL:Config(upgrade)] isEqual:oldApplied]);
    CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentApply,&e)!=nil);upgradeDoc=Doc(ReadPrefs(upgrade));CHECK([Node(upgradeDoc,@"dd.adaptive_layout.enabled")[@"v"] isEqual:@"false"]);CHECK([Node(upgradeDoc,@"ios.adaptive_layout.is_iphone_ultra") isEqual:ultra]);
    CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentBackup,&e)!=nil);for(NSString *path in hashes)CHECK([[NSData dataWithContentsOfFile:path] isEqual:hashes[path]]);
    CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentRestore,&e)!=nil);upgradeDoc=Doc(ReadPrefs(upgrade));CHECK([Node(upgradeDoc,@"adaptive_layout.ios_models") isEqual:oldModel]);CHECK([Node(upgradeDoc,@"dd.adaptive_layout.enabled") isEqual:oldBool]);CHECK([Node(upgradeDoc,@"ios.adaptive_layout.is_iphone_ultra") isEqual:ultra]);
    // Legacy true can also be restored directly, without applying the new scheme.
    CHECK([oldApplied writeToURL:Config(upgrade) atomically:YES]);CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentRestore,&e)!=nil);CHECK([Node(Doc(ReadPrefs(upgrade)),@"dd.adaptive_layout.enabled") isEqual:oldBool]);
    // A false boolean with altered metadata is not mistaken for the old profile.
    CHECK([oldApplied writeToURL:Config(upgrade) atomically:YES]);upgradePrefs=ReadPrefs(upgrade);upgradeDoc=Doc(upgradePrefs);for(NSMutableDictionary *n in upgradeDoc[@"list"])if([n[@"n"] isEqual:@"dd.adaptive_layout.enabled"])n[@"pv"]=@999;
    CHECK(Save(upgrade,upgradePrefs,upgradeDoc));NSData *changedMetadata=[NSData dataWithContentsOfURL:Config(upgrade)];CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentApply,&e)==nil);CHECK(BGRunExperiment(upgrade,backup,model,BGExperimentRestore,&e)==nil);CHECK([[NSData dataWithContentsOfURL:Config(upgrade)] isEqual:changedMetadata]);
    // Preserve an absent ultra node too; never invent it during apply or restore.
    CHECK(Node(Doc(ReadPrefs(existing)),@"ios.adaptive_layout.is_iphone_ultra")==nil);
    printf("PASS: %lu experiment backup, apply, verify, conflict, restore and path assertions\n",(unsigned long)checks);
}return 0;}
