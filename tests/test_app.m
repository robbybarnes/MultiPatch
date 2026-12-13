// Exercise the compiled AppKit delegate and shared engine without launching an installed copy.
#import "MPFileRow.h"
#import "MPPatchEngine.h"
#import "MPPatchInfo.h"
#import "MPPatchWindow.h"

@interface MPPatchWindow (Tests)
- (void)selectMode:(NSInteger)index;
- (void)setInput:(NSURL *)file atIndex:(NSInteger)index;
- (void)setOutput:(NSURL *)file;
- (void)run:(id)sender;
@end

// Inject an event at the first progress update, deterministically before publication.
@interface TestProgress : MPPatchProgress
@property (copy) void (^event)(void);
@end

@implementation TestProgress
- (void)setCompletedUnitCount:(int64_t)value {
    [super setCompletedUnitCount:value];
    if (value > 0 && value < self.totalUnitCount && self.event) {
        void (^event)(void) = self.event;
        self.event = nil;
        event();
    }
}
@end

static NSURL *file(NSString *name) {
    return [NSURL fileURLWithPath:name];
}

static NSData *bytes(NSString *string) {
    return [string dataUsingEncoding:NSUTF8StringEncoding];
}

static MPPatchResult *create(TestProgress *job) {
    [job becomeCurrentWithPendingUnitCount:0];
    MPPatchResult *result = [MPPatchEngine createPatch:BPSDELTA original:@"old" modified:@"new" output:@"dest"];
    [job resignCurrent];
    assert(job.event == nil);
    return result;
}

static void testPublication(void) {
    MPOutputSelection *empty = [[MPOutputSelection alloc] initWithURL:file(@"dest")];
    assert(empty.isCurrent);
    assert([bytes(@"first") writeToFile:@"dest" atomically:NO]);
    assert(!empty.isCurrent);
    MPOutputSelection *selected = [[MPOutputSelection alloc] initWithURL:file(@"dest")];
    assert(selected.isCurrent);
    TestProgress *job = [TestProgress job];
    __weak TestProgress *weakJob = job;
    job.event = ^{ [weakJob requestCancellation]; };
    assert(create(job).status == MPPatchCancelled);
    assert([[NSData dataWithContentsOfFile:@"dest"] isEqual:bytes(@"first")]);

    job = [TestProgress job];
    job.event = ^{
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:@"dest"];
        assert(handle);
        [handle writeData:bytes(@"later")];
        [handle closeFile];
    };
    MPPatchResult *result = create(job);
    assert(!selected.isCurrent);
    assert(result.status == MPPatchFailure && [result.Message containsString:@"changed"]);
    assert([[NSData dataWithContentsOfFile:@"dest"] isEqual:bytes(@"later")]);
    for (NSString *path in [NSFileManager.defaultManager contentsOfDirectoryAtPath:@"." error:nil])
        assert(![path hasPrefix:@".multipatch-"]);
}

static void testVerification(void) {
    for (NSNumber *number in @[@(BPSDELTA), @(XDELTAPAT), @(IPSPAT), @(PPFPAT), @(BSDIFFPAT)]) {
        PatchFormat format = number.integerValue;
        assert([MPPatchEngine createPatch:format original:@"old" modified:@"new" output:@"patch"].published);
        MPPatchResult *result = [MPPatchEngine applyPatch:@"patch" toFile:@"old" output:@"result" ignoreChecksum:NO];
        assert(result.published);
        assert([[NSData dataWithContentsOfFile:@"result"] isEqual:[NSData dataWithContentsOfFile:@"new"]]);
        BOOL checked = format == BPSDELTA || format == XDELTAPAT;
        assert(result.verification.length && [result.verification hasPrefix:@"Verified"] == checked);
        if (checked) {
            result = [MPPatchEngine applyPatch:@"patch" toFile:@"old" output:@"result" ignoreChecksum:YES];
            assert(result.published);
            assert([result.verification containsString:@"disabled"] || [result.Message containsString:@"disabled"]);
        }
    }
    assert([MPPatchEngine createPatch:BPSPAT original:@"old" modified:@"new" output:@"edit"].published);
    NSArray *rows = [MPPatchInfo rowsForURL:file(@"edit")];
    assert([rows[0][1] isEqual:@"BPS"] && [rows[2][1] isEqual:rows[3][1]]);
    assert([rows[4][1] length] == 8 && ![rows[4][1] isEqual:rows[5][1]]);
    assert([bytes(@"BPS1") writeToFile:@"short" atomically:NO]);
    assert([MPPatchInfo rowsForURL:file(@"short")].count == 2);
}

static void testForm(MPPatchWindow *window) {
    NSButton *button = [window valueForKey:@"primary"];
    NSToolbarItem *info = [window valueForKey:@"info"];
    NSToolbarItemGroup *mode = [window valueForKey:@"mode"];
    MPFileRow *first = [window valueForKey:@"first"];
    MPFileRow *second = [window valueForKey:@"second"];
    assert(button && !button.enabled && mode && info && !info.enabled);
    first.acceptFileDrop(file(@"edit"));
    [window setInput:file(@"old") atIndex:1];
    [window setOutput:file(@"result")];
    assert(button.enabled && info.enabled);
    second.acceptFileDrop(file(@"new"));
    assert(!button.enabled && ![window valueForKeyPath:@"apply.output"]);
    assert([window valueForKeyPath:@"apply.directory"]);
    [window setInput:file(@"old") atIndex:1];
    [window setOutput:file(@"result")];
    mode.selectedIndex = 1;
    assert([NSApp sendAction:mode.action to:mode.target from:mode]);
    assert(mode.selectedIndex == 1 && !button.enabled && !info.enabled);
    first.acceptFileDrop(file(@"old"));
    second.acceptFileDrop(file(@"new"));
    [window setOutput:file(@"patch")];
    assert(button.enabled);
    [window setInput:file(@"old") atIndex:1];
    assert(!button.enabled && ![window valueForKeyPath:@"create.output"]);
    [window setOutput:file(@"patch")];
    NSPopUpButton *formats = [window valueForKey:@"formats"];
    [formats selectItemWithTag:IPSPAT];
    [formats sendAction:formats.action to:formats.target];
    assert(!button.enabled && ![window valueForKeyPath:@"create.output"]);
    [window selectMode:0];
    assert(mode.selectedIndex == 0 && button.enabled && info.enabled);
    [window openPatchURL:file(@"edit")];
    assert(!button.enabled && ![window valueForKeyPath:@"apply.output"]);
    [window setOutput:file(@"ui-output")];
    [window run:nil];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (button.enabled && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(!button.enabled && ![window valueForKeyPath:@"apply.output"]);
    assert([[NSData dataWithContentsOfFile:@"ui-output"] isEqual:[NSData dataWithContentsOfFile:@"new"]]);
    if (window.attachedSheet) [window endSheet:window.attachedSheet];
    [window orderOut:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
        NSNib *nib = [[NSNib alloc] initWithNibNamed:@"MainMenu" bundle:bundle];
        NSArray *objects __attribute__((objc_precise_lifetime)) = nil;
        assert([nib instantiateWithOwner:NSApp topLevelObjects:&objects]);
        [NSApp.delegate applicationWillFinishLaunching:[NSNotification notificationWithName:
            NSApplicationWillFinishLaunchingNotification object:NSApp]];
        MPPatchWindow *window = [(id)NSApp.delegate valueForKey:@"window"];
        assert(window);
        [window setFrameOrigin:NSMakePoint(-50000, -50000)];
        NSMutableData *data = [NSMutableData dataWithLength:65536];
        assert([data writeToFile:@"old" atomically:NO]);
        ((uint8_t *)data.mutableBytes)[30000] = 42;
        assert([data writeToFile:@"new" atomically:NO]);
        testPublication();
        testVerification();
        testForm(window);
        puts("AppKit, patch metadata, verification, cancellation and destination checks passed.");
    }
    return 0;
}
