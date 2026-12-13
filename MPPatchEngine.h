#import <Foundation/Foundation.h>
#import "MPPatchResult.h"

typedef NS_ENUM(NSInteger, PatchFormat) {
    UNKNOWNPAT, UPSPAT, XDELTAPAT, IPSPAT, PPFPAT, BSDIFFPAT, BPSPAT, BPSDELTA, RUPPAT
};

// Records what the user agreed to replace in the Save panel.
@interface MPOutputSelection : NSObject
- (instancetype)initWithURL:(NSURL *)url;
@property (readonly) NSURL *url;
- (BOOL)isCurrent;
@end

// The UI makes this progress current for the duration of a synchronous engine call.
@interface MPPatchProgress : NSProgress
+ (instancetype)job;
- (void)requestCancellation;
@end

@interface MPPatchEngine : NSObject
+ (PatchFormat)detectPatchAtPath:(NSString *)path;
+ (PatchFormat)creationFormatForPath:(NSString *)path;
+ (NSArray<NSNumber *> *)creationFormats;
+ (PatchFormat)creationFormatForOption:(NSString *)option;
+ (NSString *)optionForFormat:(PatchFormat)format;
+ (NSString *)detectedNameForFormat:(PatchFormat)format;
+ (NSString *)nameForFormat:(PatchFormat)format;
+ (NSArray<NSString *> *)extensionsForFormat:(PatchFormat)format;
+ (MPPatchResult *)applyPatch:(NSString *)patch toFile:(NSString *)source output:(NSString *)output
               ignoreChecksum:(BOOL)ignoreChecksum;
+ (MPPatchResult *)createPatch:(PatchFormat)format original:(NSString *)source
                     modified:(NSString *)modified output:(NSString *)output;
@end
