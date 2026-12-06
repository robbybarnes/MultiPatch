#import <Foundation/Foundation.h>
#import "MPPatchResult.h"

typedef NS_ENUM(NSInteger, PatchFormat) {
    UNKNOWNPAT, UPSPAT, XDELTAPAT, IPSPAT, PPFPAT, BSDIFFPAT, BPSPAT, BPSDELTA, RUPPAT
};

@interface MPPatchEngine : NSObject
+ (PatchFormat)detectPatchAtPath:(NSString *)path;
+ (PatchFormat)creationFormatForPath:(NSString *)path;
+ (NSArray<NSNumber *> *)creationFormats;
+ (NSString *)nameForFormat:(PatchFormat)format;
+ (NSArray<NSString *> *)extensionsForFormat:(PatchFormat)format;
+ (MPPatchResult *)applyPatch:(NSString *)patch toFile:(NSString *)source output:(NSString *)output
               ignoreChecksum:(BOOL)ignoreChecksum;
+ (MPPatchResult *)createPatch:(PatchFormat)format original:(NSString *)source
                     modified:(NSString *)modified output:(NSString *)output;
@end
