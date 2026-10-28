#import "JustAudioEqualizer.h"
#import <MediaToolbox/MediaToolbox.h>
#import <os/lock.h>
#import <math.h>
#import <string.h>

/// Ten octave-ish bands, the same centres the Flutter UI draws.
static const int kLIPEQBandCount = 10;
static const double kLIPEQFrequencies[kLIPEQBandCount] = {32,   64,   125,  250, 500,
                                                          1000, 2000, 4000, 8000, 16000};
/// Q of 1.41 is roughly a one-octave bandwidth, which keeps the bands from
/// fighting each other when several are boosted at once.
static const double kLIPEQBandQ = 1.41;
static const int kLIPEQMaxChannels = 8;

#pragma mark - Shared parameters

/// Parameters are written from the platform thread and read from the audio
/// thread, so they live behind a spin lock instead of object properties.
static os_unfair_lock gLIPEQParamLock = OS_UNFAIR_LOCK_INIT;
static BOOL gLIPEQEnabled = NO;
static double gLIPEQPreamp = 0;
static double gLIPEQGains[kLIPEQBandCount];
static unsigned long gLIPEQVersion = 1;

typedef struct {
    double b0, b1, b2, a1, a2;
} LIPEQBiquad;

/// One instance per player item; released from the tap's finalize callback.
@interface LIPEQTapState : NSObject {
  @public
    double sampleRate;
    BOOL nonInterleaved;
    BOOL formatSupported;
    BOOL enabled;
    double preamp;
    unsigned long syncedVersion;
    LIPEQBiquad coeffs[kLIPEQBandCount];
    double gains[kLIPEQBandCount];
    double z1[kLIPEQBandCount][kLIPEQMaxChannels];
    double z2[kLIPEQBandCount][kLIPEQMaxChannels];
}
@end

@implementation LIPEQTapState
@end

@interface JustAudioEqualizer ()
/// Called from the tap's finalize callback, possibly off the main thread.
- (void)forgetState:(LIPEQTapState *)state;
@end

#pragma mark - DSP

static void LIPEQRecalculate(LIPEQTapState *state) {
    if (state->sampleRate <= 0) return;
    const double nyquist = state->sampleRate * 0.49;
    for (int i = 0; i < kLIPEQBandCount; i++) {
        const double f0 = kLIPEQFrequencies[i];
        if (f0 >= nyquist) {
            // Above Nyquist the band would be meaningless: pass through.
            state->coeffs[i] = (LIPEQBiquad){1, 0, 0, 0, 0};
            continue;
        }
        const double A = pow(10.0, state->gains[i] / 40.0);
        const double w0 = 2.0 * M_PI * f0 / state->sampleRate;
        const double alpha = sin(w0) / (2.0 * kLIPEQBandQ);
        const double cosw0 = cos(w0);
        const double a0 = 1.0 + alpha / A;
        state->coeffs[i].b0 = (1.0 + alpha * A) / a0;
        state->coeffs[i].b1 = (-2.0 * cosw0) / a0;
        state->coeffs[i].b2 = (1.0 - alpha * A) / a0;
        state->coeffs[i].a1 = (-2.0 * cosw0) / a0;
        state->coeffs[i].a2 = (1.0 - alpha / A) / a0;
    }
}

static inline void LIPEQProcessChannel(LIPEQTapState *state, int channel,
                                       float *data, UInt32 frames, double gain) {
    if (channel >= kLIPEQMaxChannels) channel = kLIPEQMaxChannels - 1;
    for (UInt32 n = 0; n < frames; n++) {
        double x = (double)data[n] * gain;
        for (int b = 0; b < kLIPEQBandCount; b++) {
            const LIPEQBiquad c = state->coeffs[b];
            const double y = c.b0 * x + state->z1[b][channel];
            state->z1[b][channel] = c.b1 * x - c.a1 * y + state->z2[b][channel];
            state->z2[b][channel] = c.b2 * x - c.a2 * y;
            x = y;
        }
        // Boosting several bands at once can push the sum past full scale;
        // tanh only near the rails keeps the cost off the common path.
        if (x > 1.0 || x < -1.0) x = tanh(x);
        data[n] = (float)x;
    }
}

#pragma mark - Tap callbacks

static void LIPEQTapPrepare(MTAudioProcessingTapRef tap, CMItemCount maxFrames,
                            const AudioStreamBasicDescription *processingFormat) {
    LIPEQTapState *state =
        (__bridge LIPEQTapState *)MTAudioProcessingTapGetStorage(tap);
    if (state == NULL) return;

    state->sampleRate = processingFormat->mSampleRate;
    state->nonInterleaved =
        (processingFormat->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    state->formatSupported =
        processingFormat->mFormatID == kAudioFormatLinearPCM &&
        (processingFormat->mFormatFlags & kAudioFormatFlagIsFloat) != 0 &&
        processingFormat->mBitsPerChannel == 32;
    memset(state->z1, 0, sizeof(state->z1));
    memset(state->z2, 0, sizeof(state->z2));
    LIPEQRecalculate(state);
}

static void LIPEQTapUnprepare(MTAudioProcessingTapRef tap) {
    // Nothing to release: filter state dies with the tap.
}

static void LIPEQTapFinalize(MTAudioProcessingTapRef tap) {
    LIPEQTapState *state =
        (__bridge LIPEQTapState *)MTAudioProcessingTapGetStorage(tap);
    if (state != NULL) [[JustAudioEqualizer shared] forgetState:state];
}

static void LIPEQTapProcess(MTAudioProcessingTapRef tap, CMItemCount numberFrames,
                            MTAudioProcessingTapFlags flags,
                            AudioBufferList *bufferListInOut,
                            CMItemCount *numberFramesOut,
                            MTAudioProcessingTapFlags *flagsOut) {
    OSStatus status = MTAudioProcessingTapGetSourceAudio(
        tap, numberFrames, bufferListInOut, flagsOut, NULL, numberFramesOut);
    if (status != noErr) return;

    LIPEQTapState *state =
        (__bridge LIPEQTapState *)MTAudioProcessingTapGetStorage(tap);
    if (state == NULL || !state->formatSupported) return;

    if (os_unfair_lock_trylock(&gLIPEQParamLock)) {
        const unsigned long version = gLIPEQVersion;
        if (version != state->syncedVersion) {
            state->syncedVersion = version;
            state->enabled = gLIPEQEnabled;
            state->preamp = gLIPEQPreamp;
            memcpy(state->gains, gLIPEQGains, sizeof(state->gains));
            LIPEQRecalculate(state);
        }
        os_unfair_lock_unlock(&gLIPEQParamLock);
    }
    if (!state->enabled) return;

    const double gain = pow(10.0, state->preamp / 20.0);
    const UInt32 frames = (UInt32)(*numberFramesOut);

    if (state->nonInterleaved) {
        for (UInt32 b = 0; b < bufferListInOut->mNumberBuffers; b++) {
            float *data = (float *)bufferListInOut->mBuffers[b].mData;
            if (data == NULL) continue;
            UInt32 count = bufferListInOut->mBuffers[b].mDataByteSize / sizeof(float);
            if (count > frames) count = frames;
            LIPEQProcessChannel(state, (int)b, data, count, gain);
        }
    } else if (bufferListInOut->mNumberBuffers > 0) {
        float *data = (float *)bufferListInOut->mBuffers[0].mData;
        const UInt32 channels = bufferListInOut->mBuffers[0].mNumberChannels;
        if (data != NULL && channels > 0) {
            UInt32 count = bufferListInOut->mBuffers[0].mDataByteSize /
                           (sizeof(float) * channels);
            if (count > frames) count = frames;
            for (UInt32 n = 0; n < count; n++) {
                float *frame = data + (size_t)n * channels;
                for (UInt32 ch = 0; ch < channels; ch++) {
                    const double in = (double)frame[ch] * gain;
                    double x = in;
                    for (int b = 0; b < kLIPEQBandCount; b++) {
                        const LIPEQBiquad c = state->coeffs[b];
                        const double y = c.b0 * x + state->z1[b][ch];
                        state->z1[b][ch] =
                            c.b1 * x - c.a1 * y + state->z2[b][ch];
                        state->z2[b][ch] = c.b2 * x - c.a2 * y;
                        x = y;
                    }
                    if (x > 1.0 || x < -1.0) x = tanh(x);
                    frame[ch] = (float)x;
                }
            }
        }
    }
}

#pragma mark - Equalizer

@interface JustAudioEqualizer () {
    // Weak: the player owns the items. Holding them here would keep every
    // played track alive (and its tap would never finalize).
    NSHashTable<AVPlayerItem *> *_trackedItems;
    NSHashTable<AVPlayerItem *> *_tappedItems;
    NSMutableSet<LIPEQTapState *> *_states;
}
@end

@implementation JustAudioEqualizer

+ (instancetype)shared {
    static JustAudioEqualizer *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[JustAudioEqualizer alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _trackedItems = [NSHashTable weakObjectsHashTable];
        _tappedItems = [NSHashTable weakObjectsHashTable];
        _states = [NSMutableSet set];
        _gains = @[];
    }
    return self;
}

- (BOOL)enabled {
    return gLIPEQEnabled;
}

- (double)preamp {
    return gLIPEQPreamp;
}

- (void)forgetState:(LIPEQTapState *)state {
    if (state == nil) return;
    // The owning item is released at this point too, and both item tables are
    // weak, so dropping the state is all that is left to do.
    @synchronized (self) {
        [_states removeObject:state];
    }
}

- (void)applyEnabled:(BOOL)enabled
               gains:(NSArray<NSNumber *> *)gains
              preamp:(double)preamp {
    os_unfair_lock_lock(&gLIPEQParamLock);
    gLIPEQEnabled = enabled;
    gLIPEQPreamp = MAX(-24.0, MIN(24.0, preamp));
    for (int i = 0; i < kLIPEQBandCount; i++) {
        double value = 0;
        if (i < (int)gains.count) value = gains[i].doubleValue;
        gLIPEQGains[i] = MAX(-24.0, MIN(24.0, value));
    }
    gLIPEQVersion++;
    os_unfair_lock_unlock(&gLIPEQParamLock);

    NSArray<AVPlayerItem *> *items;
    @synchronized (self) {
        _gains = [gains copy] ?: @[];
        items = _trackedItems.allObjects;
    }
    for (AVPlayerItem *item in items) {
        if (enabled) {
            [self attachTapToItem:item];
        } else {
            item.audioMix = nil;
            @synchronized (self) {
                [_tappedItems removeObject:item];
            }
        }
    }
}

- (void)attachToItem:(AVPlayerItem *)item {
    if (item == nil) return;
    @synchronized (self) {
        [_trackedItems addObject:item];
    }
    if (gLIPEQEnabled) [self attachTapToItem:item];
}

- (void)detachFromItem:(AVPlayerItem *)item {
    if (item == nil) return;
    @synchronized (self) {
        [_trackedItems removeObject:item];
        [_tappedItems removeObject:item];
    }
}

- (void)attachTapToItem:(AVPlayerItem *)item {
    if (item == nil) return;
    @synchronized (self) {
        if ([_tappedItems containsObject:item]) return;
    }
    // Never touch `asset.tracks` synchronously here: for a remote URL it can
    // block the main thread while the header is fetched. The key-load callback
    // fires immediately for assets that are already loaded.
    AVAsset *asset = item.asset;
    if (asset == nil) return;
    [asset loadValuesAsynchronouslyForKeys:@[ @"tracks" ]
                        completionHandler:^{
                          NSArray<AVAssetTrack *> *loaded =
                              [asset tracksWithMediaType:AVMediaTypeAudio];
                          if (loaded.count == 0) return;
                          const CMPersistentTrackID trackID =
                              loaded.firstObject.trackID;
                          dispatch_async(dispatch_get_main_queue(), ^{
                            if (!gLIPEQEnabled) return;
                            [self installTapOnItem:item trackID:trackID];
                          });
                        }];
}

- (void)installTapOnItem:(AVPlayerItem *)item
                 trackID:(CMPersistentTrackID)trackID {
    if (trackID == kCMPersistentTrackID_Invalid) return;
    @synchronized (self) {
        if ([_tappedItems containsObject:item]) return;
    }

    LIPEQTapState *state = [[LIPEQTapState alloc] init];
    state->syncedVersion = 0;
    MTAudioProcessingTapCallbacks callbacks = {
        .version = kMTAudioProcessingTapCallbacksVersion_0,
        .clientInfo = (__bridge void *)state,
        .init = NULL,
        .finalize = LIPEQTapFinalize,
        .prepare = LIPEQTapPrepare,
        .unprepare = LIPEQTapUnprepare,
        .process = LIPEQTapProcess,
    };

    MTAudioProcessingTapRef tap = NULL;
    OSStatus status = MTAudioProcessingTapCreate(
        kCFAllocatorDefault, &callbacks,
        kMTAudioProcessingTapCreationFlag_PostEffects, &tap);
    if (status != noErr || tap == NULL) return;

    // The tap holds no strong reference to clientInfo, so keep the state alive
    // here until finalize hands it back.
    @synchronized (self) {
        [_states addObject:state];
    }

    AVMutableAudioMixInputParameters *parameters =
        [AVMutableAudioMixInputParameters audioMixInputParameters];
    parameters.trackID = trackID;
    parameters.audioTapProcessor = tap;
    CFRelease(tap);

    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[ parameters ];
    item.audioMix = mix;

    @synchronized (self) {
        [_tappedItems addObject:item];
    }
}

@end
