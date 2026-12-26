#import "TouchBarKit.h"

#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kCoreBrightnessPath = @"/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness";
static NSString *const kDFRBrightnessPath = @"/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness";

/// CoreBrightness display type for the Dynamic Function Row (Touch Bar).
static const int kCBDisplayTypeDFR = 3;
/// Display ID 0/1 is the built-in panel; never write to it.
static const int kMinimumDFRDisplayID = 2;
/// DFRDisplayState value while the Touch Bar is powered on.
static const NSInteger kDFRDisplayStateActive = 2;
/// DFRDimmingStep ladder while the panel is powered on:
///   1 = active, 2 = dimmed (keyboard-backlight timeout), 4 = low-power "off"
///   (rendering stops; faulty panels glow/flash here).
static const NSInteger kDFRDimmingStepActive = 1;
static const NSInteger kDFRDimmingStepDimmed = 2;
static const NSInteger kDFRDimmingStepLowPower = 4;
/// User input seen this recently after we lifted the panel means we must
/// restore the active step ourselves (see guardIdleFlickerUnlocked).
static const double kHIDInputIdleThresholdSeconds = 1.0;
/// Brightness clamping: below ~5% the panel is effectively off, and the slider
/// minimum is 5%.
static const double kMinimumBrightness = 0.05;
static const double kMaximumBrightness = 1.0;
/// Re-apply brightness when the system has drifted more than this from target.
static const double kBrightnessDriftTolerance = 0.02;

#pragma mark - Private framework loading

// Function pointer types for the private APIs we call. The copy* methods
// return +1 retained objects, hence NS_RETURNS_RETAINED so ARC balances them.
typedef id (*TBCopyGlobalFn)(id, SEL, id) NS_RETURNS_RETAINED;
typedef id (*TBCopyDisplayFn)(id, SEL, id, unsigned long long) NS_RETURNS_RETAINED;
typedef BOOL (*TBSetDisplayFn)(id, SEL, id, id, unsigned long long);
typedef void (*TBCancelFn)(id, SEL);
typedef int (*TBGetIntFn)(id, SEL);
typedef long long (*TBGetLongLongFn)(id, SEL);
typedef BOOL (*TBDimToStepFn)(id, SEL, long long, float);
typedef id (*TBNewFn)(id, SEL) NS_RETURNS_RETAINED;
typedef BOOL (*TBActivateFn)(id, SEL, NSError *__autoreleasing *);

static BOOL TBLoadPrivateFrameworks(void) {
    static BOOL loaded = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *cb = dlopen(kCoreBrightnessPath.UTF8String, RTLD_NOW);
        void *dfr = dlopen(kDFRBrightnessPath.UTF8String, RTLD_NOW);
        loaded = (cb != NULL) &&
                 (dfr != NULL) &&
                 (objc_getClass("BrightnessSystemClient") != Nil) &&
                 (objc_getClass("DFRBrightnessClient") != Nil);
    });
    return loaded;
}

static double TBClampBrightness(double value) {
    if (!isfinite(value)) return kMaximumBrightness;
    if (value < kMinimumBrightness) return kMinimumBrightness;
    if (value > kMaximumBrightness) return kMaximumBrightness;
    return value;
}

/// Seconds since the last HID input; large when unknown so we never restore spuriously.
static double TBHIDIdleSeconds(void) {
    static io_registry_entry_t hidSystem = MACH_PORT_NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        hidSystem = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("IOHIDSystem"));
    });
    if (!hidSystem) return 1e9;

    CFTypeRef value = IORegistryEntryCreateCFProperty(hidSystem, CFSTR("HIDIdleTime"), kCFAllocatorDefault, 0);
    if (!value) return 1e9;
    long long nanoseconds = 0;
    BOOL ok = CFGetTypeID(value) == CFNumberGetTypeID() &&
              CFNumberGetValue(value, kCFNumberSInt64Type, &nanoseconds);
    CFRelease(value);
    return ok ? (double)nanoseconds / 1e9 : 1e9;
}

BOOL TBLidIsClosed(void) {
    static io_registry_entry_t rootDomain = MACH_PORT_NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        rootDomain = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("IOPMrootDomain"));
    });
    if (!rootDomain) return NO;

    CFTypeRef value = IORegistryEntryCreateCFProperty(rootDomain, CFSTR("AppleClamshellState"), kCFAllocatorDefault, 0);
    if (!value) return NO;
    BOOL closed = CFGetTypeID(value) == CFBooleanGetTypeID() && CFBooleanGetValue(value);
    CFRelease(value);
    return closed;
}

#pragma mark - TBTouchBarStatus

@interface TBTouchBarStatus ()
@property (nonatomic, readwrite) BOOL available;
@property (nonatomic, readwrite) NSInteger displayID;
@property (nonatomic, readwrite) BOOL autoBrightness;
@property (nonatomic, readwrite) double brightness;
@property (nonatomic, readwrite) double nits;
@property (nonatomic, readwrite) double physicalNits;
@property (nonatomic, readwrite) NSInteger displayState;
@property (nonatomic, readwrite) NSInteger dimmingStep;
@end

@implementation TBTouchBarStatus

- (BOOL)active {
    return self.displayState == kDFRDisplayStateActive;
}

- (NSString *)description {
    return [NSString stringWithFormat:
            @"<TBTouchBarStatus display=%ld brightness=%.3f nits=%.1f auto=%d state=%ld step=%ld active=%d>",
            (long)self.displayID, self.brightness, self.nits, self.autoBrightness,
            (long)self.displayState, (long)self.dimmingStep, self.active];
}

@end

#pragma mark - TBTouchBarController

@implementation TBTouchBarController {
    NSRecursiveLock *_lock;
    id _cbClient;
    id _dfrClient;
    /// YES while we are holding the panel at the dimmed step after lifting it
    /// out of the low-power flicker step.
    BOOL _liftedFromLowPowerStep;
    /// Verified DFR display ID for the lifetime of the current clients, or -1.
    int _cachedDisplayID;
    /// Consecutive failed dimming-step reads; triggers a client reconnect.
    NSUInteger _guardReadFailures;
}

+ (TBTouchBarController *)sharedController {
    static TBTouchBarController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TBTouchBarController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSRecursiveLock alloc] init];
        _cachedDisplayID = -1;
        (void)TBLoadPrivateFrameworks();
    }
    return self;
}

- (void)dealloc {
    [self resetClients];
}

- (BOOL)frameworkAvailable {
    return TBLoadPrivateFrameworks();
}

#pragma mark Client lifecycle (call with _lock held)

- (void)resetClientsUnlocked {
    if (_cbClient) {
        SEL cancelSel = sel_registerName("cancel");
        if ([_cbClient respondsToSelector:cancelSel]) {
            ((TBCancelFn)objc_msgSend)(_cbClient, cancelSel);
        }
    }
    _cbClient = nil;
    _dfrClient = nil;
    _liftedFromLowPowerStep = NO;
    _cachedDisplayID = -1;
    _guardReadFailures = 0;
}

- (BOOL)ensureClientsUnlocked {
    if (!TBLoadPrivateFrameworks()) return NO;

    if (!_cbClient) {
        Class cbClass = objc_getClass("BrightnessSystemClient");
        if (cbClass) {
            _cbClient = ((TBNewFn)objc_msgSend)((id)cbClass, sel_registerName("new"));
        }
        // Some macOS builds only expose properties after an explicit activation.
        if (_cbClient) {
            id testList = [self copyGlobalKeyUnlocked:@"CBDisplayList"];
            if (!testList) {
                SEL activateSel = sel_registerName("activateWithError:");
                if ([_cbClient respondsToSelector:activateSel]) {
                    NSError *__autoreleasing error = nil;
                    ((TBActivateFn)objc_msgSend)(_cbClient, activateSel, &error);
                }
            }
        }
    }

    if (!_dfrClient) {
        Class dfrClass = objc_getClass("DFRBrightnessClient");
        if (dfrClass) {
            _dfrClient = ((TBNewFn)objc_msgSend)((id)dfrClass, sel_registerName("new"));
        }
    }

    return _cbClient != nil && _dfrClient != nil;
}

#pragma mark Property helpers (call with _lock held)

- (nullable id)copyGlobalKeyUnlocked:(NSString *)key {
    if (!_cbClient) return nil;
    SEL sel = sel_registerName("copyPropertyForKey:");
    if (![_cbClient respondsToSelector:sel]) return nil;
    return ((TBCopyGlobalFn)objc_msgSend)(_cbClient, sel, key);
}

- (nullable id)copyKeyUnlocked:(NSString *)key display:(unsigned long long)display {
    if (!_cbClient) return nil;
    SEL sel = sel_registerName("copyPropertyForKey:andDisplay:");
    if (![_cbClient respondsToSelector:sel]) return nil;
    return ((TBCopyDisplayFn)objc_msgSend)(_cbClient, sel, key, display);
}

- (BOOL)setKeyUnlocked:(NSString *)key value:(id)value display:(unsigned long long)display {
    if (!_cbClient) return NO;
    SEL sel = sel_registerName("setProperty:withKey:andDisplay:");
    if (![_cbClient respondsToSelector:sel]) return NO;
    return ((TBSetDisplayFn)objc_msgSend)(_cbClient, sel, value, key, display) ? YES : NO;
}

#pragma mark Display discovery (call with _lock held)

- (BOOL)displayIsTouchBarUnlocked:(int)display {
    if (display < kMinimumDFRDisplayID) return NO;
    id type = [self copyKeyUnlocked:@"CBDisplayType" display:(unsigned long long)display];
    return [type isKindOfClass:[NSNumber class]] &&
           [(NSNumber *)type intValue] == kCBDisplayTypeDFR;
}

- (int)findTouchBarDisplayIDUnlocked {
    if (![self ensureClientsUnlocked]) return -1;

    // The display list is stable for the lifetime of a client. Reuse the
    // verified DFR display ID instead of re-querying CoreBrightness every tick.
    if (_cachedDisplayID >= kMinimumDFRDisplayID) {
        return _cachedDisplayID;
    }

    int found = -1;
    if (_dfrClient) {
        SEL sel = sel_registerName("getDFRDisplayID");
        if ([_dfrClient respondsToSelector:sel]) {
            int candidate = ((TBGetIntFn)objc_msgSend)(_dfrClient, sel);
            if ([self displayIsTouchBarUnlocked:candidate]) {
                found = candidate;
            }
        }
    }

    // Fallback: scan CoreBrightness's display list for the DFR display only.
    if (found < 0) {
        id list = [self copyGlobalKeyUnlocked:@"CBDisplayList"];
        NSArray *displayIDs = nil;
        if ([list isKindOfClass:[NSDictionary class]]) {
            displayIDs = ((NSDictionary *)list)[@"CBDisplayDeviceIDs"];
        } else if ([list isKindOfClass:[NSArray class]]) {
            displayIDs = (NSArray *)list;
        }
        if ([displayIDs isKindOfClass:[NSArray class]]) {
            for (id item in displayIDs) {
                if (![item isKindOfClass:[NSNumber class]]) continue;
                int display = [(NSNumber *)item intValue];
                if ([self displayIsTouchBarUnlocked:display]) {
                    found = display;
                    break;
                }
            }
        }
    }

    _cachedDisplayID = found;
    return found;
}

- (int)verifiedTouchBarDisplayIDUnlocked {
    int display = [self findTouchBarDisplayIDUnlocked];
    if (display >= kMinimumDFRDisplayID) return display;

    // XPC handles can go stale after sleep/wake or a TouchBarServer restart.
    [self resetClientsUnlocked];
    return [self findTouchBarDisplayIDUnlocked];
}

#pragma mark Reading status (call with _lock held)

- (nullable TBTouchBarStatus *)statusUnlocked {
    return [self readStatusUnlockedAllowRetry:YES];
}

- (nullable TBTouchBarStatus *)readStatusUnlockedAllowRetry:(BOOL)allowRetry {
    int display = [self verifiedTouchBarDisplayIDUnlocked];
    if (display < kMinimumDFRDisplayID) return nil;

    unsigned long long disp = (unsigned long long)display;
    id autoObj = [self copyKeyUnlocked:@"DisplayBrightnessAuto" display:disp];
    id brightObj = [self copyKeyUnlocked:@"DisplayBrightness" display:disp];

    // Neither property answered: the XPC connection is stale (TouchBarServer
    // restarted, sleep/wake). Rebuild the clients and retry once.
    if (!autoObj && !brightObj) {
        if (allowRetry) {
            [self resetClientsUnlocked];
            return [self readStatusUnlockedAllowRetry:NO];
        }
        return nil;
    }

    TBTouchBarStatus *st = [[TBTouchBarStatus alloc] init];
    st.available = YES;
    st.displayID = display;
    st.autoBrightness = YES;

    if ([autoObj isKindOfClass:[NSNumber class]]) {
        st.autoBrightness = [(NSNumber *)autoObj boolValue];
    }

    if ([brightObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)brightObj;
        id value = dict[@"Brightness"];
        id nits = dict[@"Nits"];
        id physical = dict[@"NitsPhysical"];
        if ([value isKindOfClass:[NSNumber class]]) st.brightness = [(NSNumber *)value doubleValue];
        if ([nits isKindOfClass:[NSNumber class]]) st.nits = [(NSNumber *)nits doubleValue];
        if ([physical isKindOfClass:[NSNumber class]]) st.physicalNits = [(NSNumber *)physical doubleValue];
    } else if ([brightObj isKindOfClass:[NSNumber class]]) {
        st.brightness = [(NSNumber *)brightObj doubleValue];
    }

    id stateObj = [self copyKeyUnlocked:@"DFRDisplayState" display:disp];
    if ([stateObj isKindOfClass:[NSNumber class]]) {
        st.displayState = [(NSNumber *)stateObj integerValue];
    } else if (_dfrClient) {
        SEL sel = sel_registerName("displayState");
        if ([_dfrClient respondsToSelector:sel]) {
            st.displayState = (NSInteger)((TBGetIntFn)objc_msgSend)(_dfrClient, sel);
        }
    }

    st.dimmingStep = [self currentDimmingStepUnlocked];

    return st;
}

/// Current DFRDimmingStep, or -1 when unavailable. `getDimmingStep` is the
/// accessor that works on Apple Silicon / current macOS; the cached property is
/// only a fallback for builds where the method is missing.
- (NSInteger)currentDimmingStepUnlocked {
    if (!_dfrClient) return -1;

    SEL sel = sel_registerName("getDimmingStep");
    if ([_dfrClient respondsToSelector:sel]) {
        return (NSInteger)((TBGetLongLongFn)objc_msgSend)(_dfrClient, sel);
    }

    SEL propSel = sel_registerName("copyPropertyForKey:");
    if ([_dfrClient respondsToSelector:propSel]) {
        id value = ((TBCopyGlobalFn)objc_msgSend)(_dfrClient, propSel, @"DFRDimmingStep");
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value integerValue];
        }
    }
    return -1;
}

- (nullable TBTouchBarStatus *)status {
    [_lock lock];
    TBTouchBarStatus *st = [self statusUnlocked];
    [_lock unlock];
    return st;
}

#pragma mark Writing

- (BOOL)writeBrightnessUnlocked:(double)brightness display:(unsigned long long)disp {
    NSDictionary *payload = @{ @"Brightness": @(brightness) };
    if ([self setKeyUnlocked:@"DisplayBrightness" value:payload display:disp]) {
        return YES;
    }
    // Older builds accept a plain number.
    return [self setKeyUnlocked:@"DisplayBrightness" value:@(brightness) display:disp];
}

- (BOOL)setBrightness:(double)brightness lockAutoBrightness:(BOOL)lockAutoBrightness {
    double clamped = TBClampBrightness(brightness);
    [_lock lock];
    int display = [self verifiedTouchBarDisplayIDUnlocked];
    if (display < kMinimumDFRDisplayID) {
        [_lock unlock];
        return NO;
    }
    unsigned long long disp = (unsigned long long)display;

    BOOL ok = YES;
    if (lockAutoBrightness) {
        ok = [self setKeyUnlocked:@"DisplayBrightnessAuto" value:@NO display:disp] && ok;
    }
    ok = [self writeBrightnessUnlocked:clamped display:disp] && ok;

    [_lock unlock];
    return ok;
}

- (BOOL)enforceBrightnessUnlocked:(double)target
                            force:(BOOL)force
                       allowRetry:(BOOL)allowRetry {
    int display = [self verifiedTouchBarDisplayIDUnlocked];
    if (display < kMinimumDFRDisplayID) return NO;
    unsigned long long disp = (unsigned long long)display;

    // Only the two properties enforcement needs (not the full status snapshot).
    id autoObj = [self copyKeyUnlocked:@"DisplayBrightnessAuto" display:disp];
    id brightObj = [self copyKeyUnlocked:@"DisplayBrightness" display:disp];

    if (!autoObj && !brightObj) {
        if (allowRetry) {
            [self resetClientsUnlocked];
            return [self enforceBrightnessUnlocked:target force:force allowRetry:NO];
        }
        return NO;
    }

    BOOL autoOn = [autoObj isKindOfClass:[NSNumber class]] ? [(NSNumber *)autoObj boolValue] : NO;
    double current = 0.0;
    if ([brightObj isKindOfClass:[NSDictionary class]]) {
        id value = ((NSDictionary *)brightObj)[@"Brightness"];
        if ([value isKindOfClass:[NSNumber class]]) current = [(NSNumber *)value doubleValue];
    } else if ([brightObj isKindOfClass:[NSNumber class]]) {
        current = [(NSNumber *)brightObj doubleValue];
    }

    BOOL ok = YES;

    // 1. Keep ambient-light auto-brightness off so the panel is never dimmed
    //    into the low-voltage flicker region in a dark room.
    if (autoOn) {
        ok = [self setKeyUnlocked:@"DisplayBrightnessAuto" value:@NO display:disp] && ok;
    }

    // 2. Re-apply the target when forced (wake, launch, preset) or drifted.
    if (force || fabs(current - target) > kBrightnessDriftTolerance) {
        ok = [self writeBrightnessUnlocked:target display:disp] && ok;
    }

    return ok;
}

- (BOOL)enforceBrightness:(double)brightness force:(BOOL)force {
    double target = TBClampBrightness(brightness);
    [_lock lock];
    BOOL ok = [self enforceBrightnessUnlocked:target force:force allowRetry:YES];
    [_lock unlock];
    return ok;
}

- (void)guardIdleFlicker {
    [_lock lock];
    [self guardIdleFlickerUnlocked];
    [_lock unlock];
}

- (void)guardIdleFlickerUnlocked {
    if (!_dfrClient && ![self ensureClientsUnlocked]) return;

    NSInteger step = [self currentDimmingStepUnlocked];
    if (step < 0) {
        // The DFR client stopped answering (e.g. TouchBarServer restarted).
        // Reconnect after a few misses so a transient hiccup doesn't thrash.
        _guardReadFailures += 1;
        if (_guardReadFailures >= 4) {
            _guardReadFailures = 0;
            [self resetClientsUnlocked];
        }
        return;
    }
    _guardReadFailures = 0;

    SEL dimSel = sel_registerName("dimToStep:withPeriod:");
    BOOL canDim = [_dfrClient respondsToSelector:dimSel];

    if (step == kDFRDimmingStepLowPower) {
        // Step 4 is the faulty low-power mode. Lift it back to the dim step:
        // TouchBarServer has already stopped rendering, so the panel stays black.
        if (canDim) {
            _liftedFromLowPowerStep =
                ((TBDimToStepFn)objc_msgSend)(_dfrClient, dimSel,
                                              (long long)kDFRDimmingStepDimmed, 0.0f) ? YES : NO;
        }
        return;
    }

    if (!_liftedFromLowPowerStep) return;

    if (step != kDFRDimmingStepDimmed) {
        // TouchBarServer moved on by itself (back to active, or powered off).
        _liftedFromLowPowerStep = NO;
        return;
    }

    // We are holding the panel at the dim step. If the user just touched a key
    // or the Touch Bar, TouchBarServer may believe the panel is already active
    // (it only writes on its own transitions), so restore the active step here.
    if (TBHIDIdleSeconds() < kHIDInputIdleThresholdSeconds) {
        if (canDim) {
            ((TBDimToStepFn)objc_msgSend)(_dfrClient, dimSel,
                                          (long long)kDFRDimmingStepActive, 0.0f);
        }
        _liftedFromLowPowerStep = NO;
    }
}

- (BOOL)restoreAutoBrightness {
    [_lock lock];
    int display = [self verifiedTouchBarDisplayIDUnlocked];
    if (display < kMinimumDFRDisplayID) {
        [_lock unlock];
        return NO;
    }
    BOOL ok = [self setKeyUnlocked:@"DisplayBrightnessAuto"
                             value:@YES
                           display:(unsigned long long)display];
    [_lock unlock];
    return ok;
}

- (void)resetClients {
    [_lock lock];
    [self resetClientsUnlocked];
    [_lock unlock];
}

@end

#pragma mark - Darwin notifications

static NSString *const kDFRDisplayStateNotification = @"com.apple.DFRBrightness.displayStateUpdate";

int32_t TBNotifyRegisterDFRDisplayState(void (^handler)(void)) {
    int32_t token = -1;
    uint32_t status = notify_register_dispatch(kDFRDisplayStateNotification.UTF8String,
                                               &token,
                                               dispatch_get_main_queue(),
                                               ^(int unusedToken) {
        (void)unusedToken;
        handler();
    });
    return status == NOTIFY_STATUS_OK ? token : -1;
}

void TBNotifyCancel(int32_t token) {
    if (token != -1) {
        notify_cancel(token);
    }
}
