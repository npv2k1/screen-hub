#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A virtual display that exists for as long as this object does.
///
/// Wraps CGVirtualDisplay, a private API that a macOS update may change. The classes are looked up
/// at run time, so on a macOS without them creation fails instead of the app not starting.
@interface SHVirtualDisplay : NSObject

@property(nonatomic, readonly) CGDirectDisplayID displayID;

/// With hiDPI, the desktop is half as large in points and twice as sharp.
/// The same serial number lets macOS remember where the user placed the display.
- (nullable instancetype)initWithName:(NSString *)name
                           pixelsWide:(uint32_t)pixelsWide
                           pixelsHigh:(uint32_t)pixelsHigh
                    sizeInMillimeters:(CGSize)size
                          refreshRate:(double)refreshRate
                                hiDPI:(BOOL)hiDPI
                         serialNumber:(uint32_t)serialNumber NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
