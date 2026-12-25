#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Not for main: fingers that follow a timetable, played as one event, as WebDriverAgent does it.
@interface DiagTouches : NSObject
/// One finger through `points`, each of them [seconds, x, y]: down at the first, up at the last.
- (void)finger:(NSArray<NSArray<NSNumber *> *> *)points;
/// Plays them all, and comes back when it is done.
- (nullable NSError *)play;
@end

NS_ASSUME_NONNULL_END
