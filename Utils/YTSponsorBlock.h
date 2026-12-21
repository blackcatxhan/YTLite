#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YTSBSegment : NSObject
@property (nonatomic, assign) double startTime;
@property (nonatomic, assign) double endTime;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *UUID;
@property (nonatomic, assign) BOOL skipped;
@end

@interface YTSponsorBlock : NSObject
+ (instancetype)sharedInstance;
- (void)fetchSegmentsForVideoID:(NSString *)videoID;
- (nullable YTSBSegment *)segmentToSkipForVideoID:(NSString *)videoID atTime:(double)currentTime;
- (double)totalSkippedDurationForVideoID:(NSString *)videoID;
- (void)triggerSkipFeedback;
- (NSArray<NSString *> *)enabledCategories;
@end

NS_ASSUME_NONNULL_END
