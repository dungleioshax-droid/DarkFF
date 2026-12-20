// DSBridgeAimTouch.inc.mm
// Aim Touch (QBLFFDS-style): lock nearest enemy inside FOV to crosshair and
// drag a virtual finger on the right side of the screen so the game camera
// rotates onto the target. No game memory is written; the only output is a
// synthetic IOHID digitizer hand/finger event stream. ESign installs strip
// the TrollStore-only private entitlements (backboard.client /
// hid.client.event-dispatch), so the dispatch runs inside SpringBoard over
// RemoteCall instead — see the backend section below.
//
// Mirrors the AIM config found in the QBL binary:
//   aimbot{ Enabled, AimFov(px), AimSpeed, AimMode, AimPart,
//           HeadRate/ChestRate/BodyRate, AimInput, IgnoreKnocked,
//           IgnoreBot, YieldRealTouch }
// plus performAimUpdate: / cancelAimTouch / cancelAimTouchOnly semantics:
// the virtual finger goes down on lock, moves every tick, and is released
// (cancelAimTouchOnly) as soon as the lock is lost.
//
// Included by DSBridge.mm after DSBridgeFreeFire.inc.mm.

#pragma mark - Aim Touch settings (atomics, menu-driven via ESP inc)

#import "IOKit+SPI.h"
#import <sys/mman.h>
#import <mach/mach_time.h>

static std::atomic<bool> g_dsAimEnabled(false);
static std::atomic<bool> g_dsAimIgnoreKnocked(true);
static std::atomic<bool> g_dsAimIgnoreBots(false);
static std::atomic<bool> g_dsAimHead(true); // YES=head bone, NO=chest (head->foot 0.30)
static std::atomic<float> g_dsAimFovPoints(160.0f);
static std::atomic<float> g_dsAimSpeed(0.35f); // smoothing factor per display tick

static bool ds_ff_aim_enabled(void) {
    return g_dsAimEnabled.load(std::memory_order_acquire);
}
static float ds_ff_aim_fov_points(void) {
    float v = g_dsAimFovPoints.load(std::memory_order_acquire);
    return (v >= 40.0f && v <= 600.0f && isfinite(v)) ? v : 160.0f;
}
static void ds_ff_aim_set_enabled(bool v) {
    g_dsAimEnabled.store(v, std::memory_order_release);
}
static void ds_ff_aim_set_ignore_knocked(bool v) {
    g_dsAimIgnoreKnocked.store(v, std::memory_order_release);
}
static void ds_ff_aim_set_ignore_bots(bool v) {
    g_dsAimIgnoreBots.store(v, std::memory_order_release);
}
static void ds_ff_aim_set_head(bool v) {
    g_dsAimHead.store(v, std::memory_order_release);
}

static void ds_ff_aim_load_defaults_once(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        auto loadBool = ^bool(NSString *key, bool fallback) {
            id val = [d objectForKey:key];
            return val ? (bool)[val boolValue] : fallback;
        };
        auto loadFloat = ^float(NSString *key, float fallback) {
            id val = [d objectForKey:key];
            return val ? (float)[val doubleValue] : fallback;
        };
        g_dsAimEnabled.store(loadBool(@"ff_aim_enabled", false), std::memory_order_release);
        g_dsAimIgnoreKnocked.store(loadBool(@"ff_aim_ignore_knocked", true), std::memory_order_release);
        g_dsAimIgnoreBots.store(loadBool(@"ff_aim_ignore_bots", false), std::memory_order_release);
        g_dsAimHead.store(loadBool(@"ff_aim_head", true), std::memory_order_release);
        float fov = loadFloat(@"ff_aim_fov", 160.0f);
        if (isfinite(fov)) g_dsAimFovPoints.store(fov, std::memory_order_release);
        float spd = loadFloat(@"ff_aim_speed", 0.35f);
        if (isfinite(spd)) g_dsAimSpeed.store(spd, std::memory_order_release);
    });
}

#pragma mark - Virtual digitizer touch backend (IOHIDEventSystemClient)

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
extern "C" {
IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);
IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef allocator, AbsoluteTime timeStamp,
                                             uint32_t type, uint32_t index, uint32_t identity,
                                             uint32_t eventMask, uint32_t buttonMask,
                                             double x, double y, double z,
                                             double tipPressure, double barrelPressure,
                                             Boolean range, Boolean touch, uint32_t options);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEventWithQuality(CFAllocatorRef allocator, AbsoluteTime timeStamp,
                                                              uint32_t index, uint32_t identity,
                                                              uint32_t eventMask,
                                                              double x, double y, double z,
                                                              double tipPressure, double twist,
                                                              double minorRadius, double majorRadius,
                                                              double quality, double density, double irregularity,
                                                              Boolean range, Boolean touch, uint32_t options);
void IOHIDEventAppendEvent(IOHIDEventRef event, IOHIDEventRef childEvent);
void IOHIDEventSetIntegerValue(IOHIDEventRef event, uint32_t field, int64_t value);
uint32_t IOHIDEventGetType(IOHIDEventRef event);
}

enum {
    kDSAimDigitizerTransducerFinger = 2,
    kDSAimDigitizerTransducerHand = 3,
    kDSAimDigitizerEventRange = 1 << 0,
    kDSAimDigitizerEventTouch = 1 << 1,
    kDSAimDigitizerEventPosition = 1 << 2,
    kDSAimDigitizerEventStart = 1 << 8,
};
static const uint32_t kDSAimHIDFieldDisplayIntegrated = (11u << 16) + 25; // DigitizerType base
static const uint32_t kDSAimFingerIndex = 7;     // away from real thumbs (1..5)
static const uint32_t kDSAimFingerIdentity = 42; // stable synthetic identity

typedef enum {
    DSAimTouchPhaseBegan,
    DSAimTouchPhaseMoved,
    DSAimTouchPhaseEnded,
} DSAimTouchPhase;

// ── ESign path: NO TrollStore private entitlements ──────────────────────
// Installed via ESign/ad-hoc, this process has no com.apple.backboard.client
// and no hid.client.event-dispatch, so a local IOHIDEventSystemClientDispatch
// is dropped by BackBoard. SpringBoard itself is fully entitled, so every
// HID call is executed inside SpringBoard over the RemoteCall channel
// (same mechanism the hosted overlay uses), lazily created on first use
// and torn down when Aim Touch is turned off.
//
// RemoteCall can only set integer registers (thread_set_state has no FP
// state), and IOHID digitizer factories take their x/y/pressure arguments
// in FP registers d0..d9. So we plant a tiny ARM64 gadget page in
// SpringBoard: the gadget loads x0..x7, d0..d9 and two stack arguments
// from a data struct, then branches (LR/SP untouched, so the target's
// pacibsp prologue still validates the RemoteCall-signed LR) to the real
// factory. All shared-cache function addresses are identical in every
// process on iOS, which is what makes RemoteArbCall itself work.

// Argument block handed to the gadget (x0 points at this in SpringBoard).
typedef struct {
    uint64_t x[8];     // 0x00
    double d[10];      // 0x40
    uint64_t target;   // 0x90 (144)
    uint64_t stack[2]; // 0x98 (152)
} DSAimRemoteArgs;     // 168 bytes

static dispatch_queue_t ds_aim_queue(void) {
    static dispatch_queue_t queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.huami.darkpubg.aimtouch",
                                      DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

// Aim-queue confined channel state.
static RemoteCall *g_dsAimProc = nil;
static BOOL g_dsAimProcOwned = NO;
static pid_t g_dsAimProcPid = 0;
static uint64_t g_dsAimGadgetPage = 0; // RX, planted once per channel
static uint64_t g_dsAimDataPage = 0;   // RW arg block
static uint64_t g_dsAimSBClient = 0;   // IOHIDEventSystemClientRef in SB

static void ds_aim_teardown_channel(void) {
    RemoteCall *owned = g_dsAimProcOwned ? g_dsAimProc : nil;
    g_dsAimProc = nil;
    g_dsAimProcOwned = NO;
    g_dsAimProcPid = 0;
    g_dsAimGadgetPage = 0;
    g_dsAimDataPage = 0;
    g_dsAimSBClient = 0;
    if (owned) {
        @try {
            [owned destroyRemoteCall];
        } @catch (__unused NSException *exception) {}
    }
}

static BOOL ds_aim_proc_usable(RemoteCall *proc) {
    if (!proc || !proc.trojanMem || proc.pid <= 1) return NO;
    // SpringBoard generation guard: g_hostedSBPid is set at HUD registration.
    if (g_hostedSBPid && proc.pid != g_hostedSBPid) return NO;
    return YES;
}

static BOOL ds_aim_ensure_channel(void) {
    if (g_dsAimProc && ds_aim_proc_usable(g_dsAimProc) && g_dsAimSBClient) {
        return YES;
    }
    ds_aim_teardown_channel();

    RemoteCall *proc = nil;
    BOOL owned = NO;
    if (ds_aim_proc_usable(g_springBoard)) {
        proc = g_springBoard; // setup-failure path keeps the channel alive
    } else {
        proc = [[RemoteCall alloc] initWithProcess:@"SpringBoard"
                            useMigFilterBypass:NO];
        owned = YES;
    }
    if (!ds_aim_proc_usable(proc)) {
        if (owned && proc) {
            @try { [proc destroyRemoteCall]; } @catch (__unused NSException *e) {}
        }
        return NO;
    }
    g_dsAimProc = proc;
    g_dsAimProcOwned = owned;
    g_dsAimProcPid = proc.pid;

    const uint64_t rwProt = (uint64_t)(PROT_READ | PROT_WRITE);
    const uint64_t mapFlags = (uint64_t)(MAP_PRIVATE | MAP_ANON);
    uint64_t codePage = DSRemoteArbCallWithTimeout(5, proc, mmap,
        (uint64_t)0, (uint64_t)0x1000, rwProt, mapFlags, (uint64_t)-1, (uint64_t)0);
    if (!codePage || codePage == UINT64_MAX) { ds_aim_teardown_channel(); return NO; }
    uint64_t dataPage = DSRemoteArbCallWithTimeout(5, proc, mmap,
        (uint64_t)0, (uint64_t)0x1000, rwProt, mapFlags, (uint64_t)-1, (uint64_t)0);
    if (!dataPage || dataPage == UINT64_MAX) { ds_aim_teardown_channel(); return NO; }

    // Gadget: ldr d0..d9 <- [x0,#64..]; stack args <- [x0,#152/160];
    // ldr x1..x7 <- [x0,#8..56]; ldr x16,[x0,#144]; ldr x0,[x0]; br x16
    uint32_t insns[24];
    int n = 0;
    for (int t = 0; t < 10; t++) {
        insns[n++] = 0xFD400000u | ((uint32_t)(64 + 8 * t) / 8 << 10) | (uint32_t)t;
    }
    insns[n++] = 0xF9400000u | ((152 / 8) << 10) | 16u;              // ldr x16,[x0,#152]
    insns[n++] = 0xF9000000u | (0u << 10) | (31u << 5) | 16u;        // str x16,[sp]
    insns[n++] = 0xF9400000u | ((160 / 8) << 10) | 16u;              // ldr x16,[x0,#160]
    insns[n++] = 0xF9000000u | (1u << 10) | (31u << 5) | 16u;        // str x16,[sp,#8]
    for (int t = 1; t < 8; t++) {
        insns[n++] = 0xF9400000u | (((8 * t) / 8) << 10) | (uint32_t)t;
    }
    insns[n++] = 0xF9400000u | ((144 / 8) << 10) | 16u;              // ldr x16,[x0,#144]
    insns[n++] = 0xF9400000u;                                        // ldr x0,[x0]
    insns[n++] = 0xD61F0220u;                                        // br x16
    if (![proc remote_write:codePage from:insns size:sizeof(insns)]) {
        ds_aim_teardown_channel();
        return NO;
    }
    uint64_t protRet = DSRemoteArbCallWithTimeout(5, proc, mprotect,
        codePage, (uint64_t)0x1000, (uint64_t)(PROT_READ | PROT_EXEC));
    if (protRet != 0) { ds_aim_teardown_channel(); return NO; }
    g_dsAimGadgetPage = codePage;
    g_dsAimDataPage = dataPage;

    uint64_t client = DSRemoteArbCallWithTimeout(5, proc,
        IOHIDEventSystemClientCreate, (uint64_t)0);
    if (!client) { ds_aim_teardown_channel(); return NO; }
    g_dsAimSBClient = client;
    return YES;
}

// Call a factory in SpringBoard with FP arguments via the planted gadget.
static uint64_t ds_aim_call_fp(RemoteCall *proc, void *fnPointer,
                                const uint64_t xargs[8], const double dargs[10],
                                uint64_t stack0, uint64_t stack1) {
    DSAimRemoteArgs args = {};
    for (int i = 0; i < 8; i++) args.x[i] = xargs[i];
    for (int i = 0; i < 10; i++) args.d[i] = dargs[i];
    args.target = (uint64_t)fnPointer;
    args.stack[0] = stack0;
    args.stack[1] = stack1;
    if (![proc remote_write:g_dsAimDataPage from:&args size:sizeof(args)]) return 0;
    return DSRemoteArbCallWithTimeout(2, proc, (void *)g_dsAimGadgetPage,
                                      g_dsAimDataPage);
}

// Runs on the aim serial queue. u/v: normalized display coords (0..1,
// origin top-left, landscape frame as rendered by the ESP layer).
static void ds_aim_remote_dispatch(DSAimTouchPhase phase, float u, float v) {
    if (!ds_aim_ensure_channel()) return;
    RemoteCall *proc = g_dsAimProc;

    u = MIN(MAX(u, 0.0f), 1.0f);
    v = MIN(MAX(v, 0.0f), 1.0f);

    uint64_t abTime = mach_absolute_time();
    // AbsoluteTime{lo,hi} packed low-first in one register.
    uint64_t ts = (uint64_t)(uint32_t)abTime |
                  ((uint64_t)(uint32_t)(abTime >> 32) << 32);

    uint32_t mask;
    uint64_t touching;
    switch (phase) {
        case DSAimTouchPhaseBegan:
            mask = kDSAimDigitizerEventRange | kDSAimDigitizerEventTouch | kDSAimDigitizerEventStart;
            touching = 1;
            break;
        case DSAimTouchPhaseMoved:
            mask = kDSAimDigitizerEventPosition;
            touching = 1;
            break;
        case DSAimTouchPhaseEnded:
        default:
            mask = kDSAimDigitizerEventRange | kDSAimDigitizerEventTouch;
            touching = 0;
            break;
    }

    // Hand collection event. Stack args: touch=1 (x7 range=0), options=0.
    const uint64_t handX[8] = { 0, ts, kDSAimDigitizerTransducerHand, 0, 0,
                                kDSAimDigitizerEventTouch, 0, 0 };
    const double zeros[10] = {};
    uint64_t hand = ds_aim_call_fp(proc, (void *)IOHIDEventCreateDigitizerEvent,
                                   handX, zeros, 1, 0);
    if (!hand) return;
    DSRemoteArbCallWithTimeout(2, proc, IOHIDEventSetIntegerValue,
                               hand, (uint64_t)kDSAimHIDFieldDisplayIntegrated, (uint64_t)1);

    const uint64_t fingerX[8] = { 0, ts, kDSAimFingerIndex, kDSAimFingerIdentity,
                                  mask, touching, touching, 0 };
    const double fingerD[10] = { (double)u, (double)v, 0, 0, 0, 5.0, 5.0, 1.0, 1.0, 1.0 };
    uint64_t finger = ds_aim_call_fp(proc,
        (void *)IOHIDEventCreateDigitizerFingerEventWithQuality,
        fingerX, fingerD, 0, 0);
    if (finger) {
        DSRemoteArbCallWithTimeout(2, proc, IOHIDEventSetIntegerValue,
                                   finger, (uint64_t)kDSAimHIDFieldDisplayIntegrated, (uint64_t)1);
        DSRemoteArbCallWithTimeout(2, proc, IOHIDEventAppendEvent, hand, finger);
    }

    DSRemoteArbCallWithTimeout(2, proc, IOHIDEventSystemClientDispatchEvent,
                               g_dsAimSBClient, hand);
    DSRemoteArbCallWithTimeout(2, proc, CFRelease, hand);
    if (finger) {
        DSRemoteArbCallWithTimeout(2, proc, CFRelease, finger);
    }
}

// Enqueue only: the state machine runs on the display thread and must never
// block on RemoteCall exception round-trips.
static void ds_aim_dispatch_touch(DSAimTouchPhase phase, float u, float v) {
    dispatch_async(ds_aim_queue(), ^{
        ds_aim_remote_dispatch(phase, u, v);
    });
}

#pragma mark - Aim Touch state machine (performAimUpdate equivalent)

typedef struct {
    bool fingerDown;
    uint64_t lockedPlayer;
    CGPoint fingerPos;   // points, ESP layer space
    CGPoint anchorPos;   // rest position of the virtual finger
    CGSize lastBounds;   // layer size at last tick, for normalized release
    CFAbsoluteTime lockLostAt;
} DSAimTouchState;

static os_unfair_lock g_dsAimLock = OS_UNFAIR_LOCK_INIT;
static DSAimTouchState g_dsAimState = {};

static void ds_aim_state_reset_locked(void) {
    g_dsAimState.fingerDown = false;
    g_dsAimState.lockedPlayer = 0;
    g_dsAimState.lockLostAt = 0;
}

// cancelAimTouchOnly: release only the virtual finger.
static void ds_ff_aim_cancel_touch_only(void) {
    bool wasDown = false;
    CGPoint pos = CGPointZero;
    CGSize bounds = CGSizeZero;
    os_unfair_lock_lock(&g_dsAimLock);
    wasDown = g_dsAimState.fingerDown;
    pos = g_dsAimState.fingerPos;
    bounds = g_dsAimState.lastBounds;
    g_dsAimState.fingerDown = false;
    os_unfair_lock_unlock(&g_dsAimLock);
    if (wasDown) {
        float w = (float)MAX(bounds.width, 1.0);
        float h = (float)MAX(bounds.height, 1.0);
        ds_aim_dispatch_touch(DSAimTouchPhaseEnded, (float)(pos.x / w), (float)(pos.y / h));
    }
}

// cancelAimTouch: full reset (finger up + drop lock + drop SB channel).
static void ds_ff_aim_cancel(void) {
    ds_ff_aim_cancel_touch_only();
    os_unfair_lock_lock(&g_dsAimLock);
    ds_aim_state_reset_locked();
    os_unfair_lock_unlock(&g_dsAimLock);
    // Queued behind the Ended dispatch above, on the aim serial queue.
    dispatch_async(ds_aim_queue(), ^{
        ds_aim_teardown_channel();
    });
}

// Aim point (normalized) for a projected player, honoring AimPart.
static bool ds_aim_player_point(const DSFFProjectedPlayer &p, bool head,
                                float *outU, float *outV) {
    if (head) {
        if (p.hasSkelHead) {
            *outU = p.skelHeadU;
            *outV = p.skelHeadV;
        } else {
            *outU = p.headU;
            *outV = p.headV;
        }
        return isfinite(*outU) && isfinite(*outV);
    }
    // Chest: 30% of the way from head to foot.
    float u = p.headU + (p.footU - p.headU) * 0.30f;
    float v = p.headV + (p.footV - p.headV) * 0.30f;
    *outU = u;
    *outV = v;
    return isfinite(u) && isfinite(v);
}

// Runs once per hosted display tick (CADisplayLink -> ds_hosted_apply_ff).
// players/count are the same snapshot the ESP draws; bounds is the ESP
// layer size in points (landscape-swapped while landscape).
static void ds_ff_aim_tick(const DSFFProjectedPlayer *players, int count, CGSize bounds) {
    ds_ff_aim_load_defaults_once();

    if (!ds_ff_aim_enabled() || !players || count <= 0 ||
        bounds.width <= 0 || bounds.height <= 0) {
        if (count <= 0 || !ds_ff_aim_enabled()) ds_ff_aim_cancel_touch_only();
        return;
    }

    const float width = (float)bounds.width;
    const float height = (float)bounds.height;
    const float fov = ds_ff_aim_fov_points();
    const float speed = MIN(MAX(g_dsAimSpeed.load(std::memory_order_acquire), 0.02f), 1.0f);
    const bool head = g_dsAimHead.load(std::memory_order_acquire);
    const bool ignoreKnocked = g_dsAimIgnoreKnocked.load(std::memory_order_acquire);
    const bool ignoreBots = g_dsAimIgnoreBots.load(std::memory_order_acquire);
    const CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    os_unfair_lock_lock(&g_dsAimLock);
    uint64_t locked = g_dsAimState.lockedPlayer;
    os_unfair_lock_unlock(&g_dsAimLock);

    // Pick target: sticky lock first (within 1.4x FOV grace), else nearest
    // to crosshair inside FOV. Distance is measured in points so the FOV
    // radius behaves identically on Y-flipped V.
    const float cx = width * 0.5f;
    const float cy = height * 0.5f;
    int bestIdx = -1;
    float bestDist = fov;
    int lockedIdx = -1;
    float lockedDist = fov * 1.4f;

    for (int i = 0; i < count; i++) {
        const DSFFProjectedPlayer &p = players[i];
        if (ignoreKnocked && p.knocked) continue;
        if (ignoreBots && p.isBot) continue;
        if (p.hpValid && p.maxHp > 0 && p.hp <= 0 && !p.knocked) continue;

        float u = 0, v = 0;
        if (!ds_aim_player_point(p, head, &u, &v)) continue;
        float dx = u * width - cx;
        float dy = v * height - cy;
        float dist = sqrtf(dx * dx + dy * dy);

        if (p.playerPtr == locked && dist < lockedDist) lockedIdx = i;
        if (dist < bestDist) {
            bestDist = dist;
            bestIdx = i;
        }
    }

    int targetIdx = (lockedIdx >= 0) ? lockedIdx : bestIdx;
    if (targetIdx < 0) {
        // No target: keep finger down stationary for a 250ms grace window
        // (snapshot hiccup), then release like cancelAimTouchOnly.
        bool shouldRelease = false;
        os_unfair_lock_lock(&g_dsAimLock);
        if (g_dsAimState.fingerDown) {
            if (g_dsAimState.lockLostAt == 0) {
                g_dsAimState.lockLostAt = now;
            } else if (now - g_dsAimState.lockLostAt > 0.25) {
                g_dsAimState.lockedPlayer = 0;
                g_dsAimState.lockLostAt = 0;
                shouldRelease = true;
            }
        }
        os_unfair_lock_unlock(&g_dsAimLock);
        if (shouldRelease) ds_ff_aim_cancel_touch_only();
        return;
    }

    const DSFFProjectedPlayer &target = players[targetIdx];
    float tu = 0, tv = 0;
    ds_aim_player_point(target, head, &tu, &tv);
    const float targetX = tu * width;
    const float targetY = tv * height;
    // Screen-space error between target and crosshair, in points.
    float errX = targetX - cx;
    float errY = targetY - cy;

    os_unfair_lock_lock(&g_dsAimLock);
    DSAimTouchState &st = g_dsAimState;
    st.lastBounds = bounds;
    st.lockedPlayer = target.playerPtr;
    st.lockLostAt = 0;
    if (!st.fingerDown) {
        // Rest the virtual finger on the right-side swipe area, clear of
        // the fire button: 80% across, mid-height. Anchor resets per lock.
        st.anchorPos = CGPointMake(width * 0.80f, height * 0.52f);
        st.fingerPos = st.anchorPos;
        st.fingerDown = true;
        CGPoint down = st.fingerPos;
        os_unfair_lock_unlock(&g_dsAimLock);
        ds_aim_dispatch_touch(DSAimTouchPhaseBegan, down.x / width, down.y / height);
        return;
    }

    // Drag finger by smoothed error. Game sensitivity scales the pixel
    // drag into camera rotation; speed (AimSpeed) is the smoothing factor.
    float stepX = errX * speed;
    float stepY = errY * speed;
    const float kMaxStep = 28.0f;
    float stepLen = sqrtf(stepX * stepX + stepY * stepY);
    if (stepLen > kMaxStep && stepLen > 0) {
        stepX *= kMaxStep / stepLen;
        stepY *= kMaxStep / stepLen;
    }
    CGPoint next = CGPointMake(st.fingerPos.x + stepX, st.fingerPos.y + stepY);

    // Clamp finger inside a 150pt zone around the anchor so a hard lock
    // can never drag the finger onto the fire / ADS buttons.
    float ax = next.x - st.anchorPos.x;
    float ay = next.y - st.anchorPos.y;
    float aLen = sqrtf(ax * ax + ay * ay);
    const float kZone = 150.0f;
    if (aLen > kZone && aLen > 0) {
        next.x = st.anchorPos.x + ax * (kZone / aLen);
        next.y = st.anchorPos.y + ay * (kZone / aLen);
    }
    next.x = MIN(MAX(next.x, 8.0f), width - 8.0f);
    next.y = MIN(MAX(next.y, 8.0f), height - 8.0f);

    float movedLen = hypotf((float)(next.x - st.fingerPos.x), (float)(next.y - st.fingerPos.y));
    st.fingerPos = next;
    CGPoint pos = st.fingerPos;
    os_unfair_lock_unlock(&g_dsAimLock);

    if (movedLen >= 0.5f) {
        ds_aim_dispatch_touch(DSAimTouchPhaseMoved, pos.x / width, pos.y / height);
    }
}
