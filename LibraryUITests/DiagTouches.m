#import "DiagTouches.h"
#import <XCTest/XCTest.h>

@interface NSObject (DiagPrivate)
- (id)initForTouchAtPoint:(CGPoint)point offset:(double)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(double)offset;
- (void)liftUpAtOffset:(double)offset;
- (id)initWithName:(NSString *)name interfaceOrientation:(long long)orientation;
- (void)addPointerEventPath:(id)path;
- (id)eventSynthesizer;
- (void)synthesizeEvent:(id)event completion:(void (^)(BOOL, NSError *))completion;
@end

@implementation DiagTouches {
    id _record;
}

- (instancetype)init {
    if ((self = [super init])) {
        _record = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"fingers" interfaceOrientation:1];
    }
    return self;
}

- (void)finger:(NSArray<NSArray<NSNumber *> *> *)points {
    id path = nil;
    double time = 0;
    for (NSArray<NSNumber *> *point in points) {
        time = point[0].doubleValue;
        CGPoint place = CGPointMake(point[1].doubleValue, point[2].doubleValue);
        if (path) {
            [path moveToPoint:place atOffset:time];
        } else {
            path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:place offset:time];
        }
    }
    [path liftUpAtOffset:time + 0.01];
    [_record addPointerEventPath:path];
}

- (NSError *)play {
    __block NSError *problem = nil;
    XCTestExpectation *done = [[XCTestExpectation alloc] initWithDescription:@"played"];
    [[(id)XCUIDevice.sharedDevice eventSynthesizer] synthesizeEvent:_record completion:^(BOOL isDone, NSError *error) {
        problem = error;
        [done fulfill];
    }];
    [XCTWaiter waitForExpectations:@[done] timeout:60];
    return problem;
}

@end
