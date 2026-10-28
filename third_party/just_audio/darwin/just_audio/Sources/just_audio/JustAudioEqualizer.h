#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Process-wide equalizer shared by every player item of the app.
///
/// iOS has no way to insert a DSP stage into an `AVPlayer` other than an
/// `MTAudioProcessingTap` attached through `AVPlayerItem.audioMix`, so the tap
/// is installed per item as it enters the player queue. Settings live here and
/// are picked up by the audio thread on the next render callback, which keeps
/// slider changes from rebuilding the audio pipeline.
@interface JustAudioEqualizer : NSObject

+ (instancetype)shared;

@property(nonatomic, readonly) BOOL enabled;
@property(nonatomic, readonly) double preamp;
@property(nonatomic, copy, readonly) NSArray<NSNumber *> *gains;

/// Applies settings coming from the Flutter side. `gains` holds ten values in
/// dB, ordered from 32 Hz to 16 kHz.
- (void)applyEnabled:(BOOL)enabled
               gains:(NSArray<NSNumber *> *)gains
              preamp:(double)preamp;

/// Installs the processing tap on the item (idempotent). Items that have no
/// audio track loaded yet are retried once the asset finishes loading.
- (void)attachToItem:(AVPlayerItem *)item;

/// Drops the item from the tracking table.
- (void)detachFromItem:(AVPlayerItem *)item;

@end

NS_ASSUME_NONNULL_END
