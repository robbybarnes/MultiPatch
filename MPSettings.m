//
//  MPSettings.m
//  MultiPatch
//
//  Created by Paul Kratt on 11/24/20.
//

#import "MPSettings.h"

@implementation MPSettings

static BOOL _ignoreChecksum;
+(BOOL)IgnoreChecksum{
    return _ignoreChecksum;
}
+(void)setIgnoreChecksum:(BOOL)value{
    _ignoreChecksum = value;
}

@end
