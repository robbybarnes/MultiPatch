//
//  MPFileTextField.m
//  MultiPatch
//

#import "MPFileTextField.h"

@implementation MPFileTextField

static NSURL *regularFileURLFromDraggingInfo(id<NSDraggingInfo> sender) {
    NSArray<NSURL *> *fileList = [[sender draggingPasteboard] readObjectsForClasses:@[[NSURL class]]
                                                                            options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (fileList.count != 1) return nil;
    NSURL *url = fileList.firstObject;
    if (!url.isFileURL) return nil;
    NSNumber *isDirectory = nil;
    if ([url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil] && isDirectory.boolValue) {
        return nil;
    }
    return url;
}

-(instancetype)initWithFrame:(NSRect)frameRect{
    if((self = [super initWithFrame:frameRect])){
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

-(instancetype)initWithCoder:(NSCoder *)coder{
    if((self = [super initWithCoder:coder])){
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

-(NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender{
    return regularFileURLFromDraggingInfo(sender) ? NSDragOperationCopy : NSDragOperationNone;
}

-(BOOL)performDragOperation:(id<NSDraggingInfo>)sender{
    if(self.acceptFileDrop){
        NSURL *url = regularFileURLFromDraggingInfo(sender);
        if(url){
            return self.acceptFileDrop(url);
        }
    }
    return NO;
}

@end
