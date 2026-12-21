#import "YTSponsorBlock.h"
#import "YTLUserDefaults.h"
#import <AudioToolbox/AudioToolbox.h>

@implementation YTSBSegment
@end

@interface YTSponsorBlock ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<YTSBSegment *> *> *segmentsCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlightVideoIDs;
@end

@implementation YTSponsorBlock

+ (instancetype)sharedInstance {
    static YTSponsorBlock *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _segmentsCache = [NSMutableDictionary dictionary];
        _inFlightVideoIDs = [NSMutableSet set];
    }
    return self;
}

- (NSArray<NSString *> *)enabledCategories {
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    NSMutableArray<NSString *> *cats = [NSMutableArray array];
    if ([defaults boolForKey:@"sbSponsor"]) [cats addObject:@"sponsor"];
    if ([defaults boolForKey:@"sbIntro"]) [cats addObject:@"intro"];
    if ([defaults boolForKey:@"sbEndcards"]) [cats addObject:@"outro"];
    if ([defaults boolForKey:@"sbSelfPromo"]) [cats addObject:@"selfpromo"];
    if ([defaults boolForKey:@"sbInteraction"]) [cats addObject:@"interaction"];
    if ([defaults boolForKey:@"sbJokes"]) [cats addObject:@"filler"];
    if ([defaults boolForKey:@"sbMusicOfftopic"]) [cats addObject:@"music_offtopic"];
    if ([defaults boolForKey:@"sbHighlight"]) [cats addObject:@"poi_highlight"];
    return cats;
}

- (void)fetchSegmentsForVideoID:(NSString *)videoID {
    if (!videoID.length) return;
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    if (![defaults boolForKey:@"enableSponsorBlock"]) return;

    NSArray<NSString *> *categories = [self enabledCategories];
    if (categories.count == 0) return;

    @synchronized (self) {
        if (self.segmentsCache[videoID] || [self.inFlightVideoIDs containsObject:videoID]) {
            return;
        }
        [self.inFlightVideoIDs addObject:videoID];
    }

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:categories options:0 error:nil];
    NSString *catsJSON = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    NSString *encodedCats = [catsJSON stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"https://sponsor.ajay.app/api/skipSegments?videoID=%@&categories=%@", videoID, encodedCats];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSMutableArray<YTSBSegment *> *parsed = [NSMutableArray array];
        if (!error && data) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:[NSArray class]]) {
                for (NSDictionary *entry in (NSArray *)json) {
                    NSArray *segTimes = entry[@"segment"];
                    if ([segTimes isKindOfClass:[NSArray class]] && segTimes.count >= 2) {
                        YTSBSegment *seg = [[YTSBSegment alloc] init];
                        seg.startTime = [segTimes[0] doubleValue];
                        seg.endTime = [segTimes[1] doubleValue];
                        seg.category = [entry[@"category"] isKindOfClass:[NSString class]] ? entry[@"category"] : @"sponsor";
                        seg.UUID = [entry[@"UUID"] isKindOfClass:[NSString class]] ? entry[@"UUID"] : @"";
                        seg.skipped = NO;
                        if (seg.endTime > seg.startTime) {
                            [parsed addObject:seg];
                        }
                    }
                }
            }
        }
        @synchronized (self) {
            self.segmentsCache[videoID] = [parsed copy];
            [self.inFlightVideoIDs removeObject:videoID];
        }
    }];
    [task resume];
}

- (nullable YTSBSegment *)segmentToSkipForVideoID:(NSString *)videoID atTime:(double)currentTime {
    if (!videoID.length) return nil;
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    if (![defaults boolForKey:@"enableSponsorBlock"]) return nil;

    NSArray<YTSBSegment *> *segments = nil;
    @synchronized (self) {
        segments = self.segmentsCache[videoID];
    }
    if (segments.count == 0) return nil;

    for (YTSBSegment *seg in segments) {
        if ([seg.category isEqualToString:@"poi_highlight"]) continue;
        if (!seg.skipped && currentTime >= seg.startTime && currentTime < (seg.endTime - 0.5)) {
            seg.skipped = YES;
            return seg;
        }
    }
    return nil;
}

- (double)totalSkippedDurationForVideoID:(NSString *)videoID {
    if (!videoID.length) return 0.0;
    NSArray<YTSBSegment *> *segments = nil;
    @synchronized (self) {
        segments = self.segmentsCache[videoID];
    }
    double total = 0.0;
    for (YTSBSegment *seg in segments) {
        if (![seg.category isEqualToString:@"poi_highlight"] && seg.endTime > seg.startTime) {
            total += (seg.endTime - seg.startTime);
        }
    }
    return total;
}

- (void)triggerSkipFeedback {
    YTLUserDefaults *defaults = [YTLUserDefaults standardUserDefaults];
    if ([defaults boolForKey:@"segmentSkipFeedback"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [generator prepare];
            [generator impactOccurred];
        });
    }
    if ([defaults boolForKey:@"segmentSkipAudio"]) {
        AudioServicesPlaySystemSound(1104);
    }
}

@end
