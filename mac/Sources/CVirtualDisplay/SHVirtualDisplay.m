#import "SHVirtualDisplay.h"
#import <unistd.h>

// Private CoreGraphics interfaces: only the parts used here.
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(copy, nonatomic) NSString *name;
@property(nonatomic) CGPoint whitePoint;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(retain, nonatomic) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation SHVirtualDisplay {
    CGVirtualDisplay *_display;
}

- (nullable instancetype)initWithName:(NSString *)name
                           pixelsWide:(uint32_t)pixelsWide
                           pixelsHigh:(uint32_t)pixelsHigh
                    sizeInMillimeters:(CGSize)size
                          refreshRate:(double)refreshRate
                                hiDPI:(BOOL)hiDPI
                         serialNumber:(uint32_t)serialNumber {
    self = [super init];
    if (!self) return nil;

    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    if (!descriptorClass || !modeClass || !settingsClass || !displayClass) return nil;

    // A renamed property raises "unrecognized selector".
    @try {
        CGVirtualDisplayDescriptor *descriptor = [[descriptorClass alloc] init];
        descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        descriptor.name = name;
        // sRGB
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
        descriptor.redPrimary = CGPointMake(0.640, 0.330);
        descriptor.greenPrimary = CGPointMake(0.300, 0.600);
        descriptor.bluePrimary = CGPointMake(0.150, 0.060);
        descriptor.maxPixelsWide = pixelsWide;
        descriptor.maxPixelsHigh = pixelsHigh;
        descriptor.sizeInMillimeters = size;
        descriptor.vendorID = 0x5348;
        descriptor.productID = 0x0001;
        descriptor.serialNum = serialNumber;

        CGVirtualDisplaySettings *settings = [[settingsClass alloc] init];
        uint32_t scale = hiDPI ? 2 : 1;
        settings.hiDPI = hiDPI ? 1 : 0;
        settings.modes = @[ [[modeClass alloc] initWithWidth:pixelsWide / scale
                                                      height:pixelsHigh / scale
                                                 refreshRate:refreshRate] ];

        _display = [[displayClass alloc] initWithDescriptor:descriptor];
        if (!_display || ![_display applySettings:settings] || _display.displayID == kCGNullDirectDisplay) return nil;
    } @catch (NSException *exception) {
        NSLog(@"CGVirtualDisplay failed: %@", exception);
        return nil;
    }
    // macOS picks a mode by itself, which may have the wrong text size or fewer pixels.
    if (![self selectModeWithWidth:pixelsWide / (hiDPI ? 2 : 1) pixelsWide:pixelsWide]) {
        NSLog(@"No %s mode for %ux%u", hiDPI ? "HiDPI" : "full-size", pixelsWide, pixelsHigh);
    }
    return self;
}

- (BOOL)selectModeWithWidth:(size_t)width pixelsWide:(size_t)pixelsWide {
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    // The modes of a new display take a moment to appear.
    for (int attempt = 0; attempt < 40; attempt++) {
        NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(self.displayID, (__bridge CFDictionaryRef)options));
        for (id item in modes) {
            CGDisplayModeRef mode = (__bridge CGDisplayModeRef)item;
            if (CGDisplayModeGetWidth(mode) == width && CGDisplayModeGetPixelWidth(mode) == pixelsWide) {
                return CGDisplaySetDisplayMode(self.displayID, mode, NULL) == kCGErrorSuccess;
            }
        }
        usleep(50000);
    }
    return NO;
}

- (CGDirectDisplayID)displayID {
    return _display.displayID;
}

@end
