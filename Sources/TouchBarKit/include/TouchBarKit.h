#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Snapshot of the Touch Bar (DFR) display's current backlight state.
@interface TBTouchBarStatus : NSObject

@property (nonatomic, readonly) BOOL available;
/// Display ID reported by CoreBrightness (normally 3 on Touch Bar Macs).
@property (nonatomic, readonly) NSInteger displayID;
/// YES while macOS's ambient-light auto-brightness controls the Touch Bar.
@property (nonatomic, readonly) BOOL autoBrightness;
/// Current brightness, 0.0 ... 1.0.
@property (nonatomic, readonly) double brightness;
/// Logical brightness in nits as reported by CoreBrightness.
@property (nonatomic, readonly) double nits;
/// Physical brightness in nits as reported by CoreBrightness.
@property (nonatomic, readonly) double physicalNits;
/// Raw DFRDisplayState; 2 means the Touch Bar is powered on / showing UI.
@property (nonatomic, readonly) NSInteger displayState;
/// Raw dimming step; 1 is normal, 2-3 is the pre-idle dim, 4+ is off/dimmed.
@property (nonatomic, readonly) NSInteger dimmingStep;
/// YES when the Touch Bar is currently powered on and interactive.
@property (nonatomic, readonly) BOOL active;

@end

/// Thin wrapper around Apple's private CoreBrightness and DFRBrightness
/// frameworks. Every write is verified to target the DFR display
/// (CBDisplayType == 3) and is refused for display ID 0/1, so the built-in
/// screen and external displays are never touched.
@interface TBTouchBarController : NSObject

@property (class, nonatomic, readonly) TBTouchBarController *sharedController;

/// YES when both private frameworks loaded successfully.
@property (nonatomic, readonly) BOOL frameworkAvailable;

/// Reads the live Touch Bar state. Returns nil when no DFR display is found.
- (nullable TBTouchBarStatus *)status;

/// Sets the Touch Bar brightness (0.05 ... 1.0). When lockAutoBrightness is YES,
/// macOS auto-brightness is disabled for the Touch Bar first so the value sticks.
- (BOOL)setBrightness:(double)brightness lockAutoBrightness:(BOOL)lockAutoBrightness;

/// One enforcement pass used by the background "keep fixed" mode: re-disables
/// auto-brightness if macOS re-enabled it, and re-applies the target brightness
/// when forced or when the system has drifted away from it.
- (BOOL)enforceBrightness:(double)brightness force:(BOOL)force;

/// Idle-flicker guard (independent of the brightness lock). On idle, macOS walks
/// the Touch Bar through dimming steps 1 → 2 → 4, where step 4 is a low-power
/// "off" state in which faulty panels glow or flash. When step 4 is observed this
/// lifts the panel back to step 2 (dimmed, rendering stopped, so it stays black).
/// If user input arrives while lifted, it restores step 1 so TouchBarServer cannot
/// leave the bar dimmed. It never powers the panel on.
- (void)guardIdleFlicker;

/// Hands the Touch Bar back to macOS auto-brightness.
- (BOOL)restoreAutoBrightness;

/// Tears down the CoreBrightness / DFRBrightness clients so they can be
/// recreated after sleep/wake or a corebrightnessd / TouchBarServer restart.
- (void)resetClients;

@end

/// Registers a handler for the Darwin notification macOS posts whenever the
/// Touch Bar display state changes (dimming, idle off, wake). The handler runs
/// on the main queue. Returns a token for TBNotifyCancel, or -1 on failure.
int32_t TBNotifyRegisterDFRDisplayState(void (^handler)(void));

/// Cancels a notification token returned by TBNotifyRegisterDFRDisplayState.
void TBNotifyCancel(int32_t token);

/// YES when the MacBook lid is closed (so the Touch Bar is not in use).
BOOL TBLidIsClosed(void);

NS_ASSUME_NONNULL_END
