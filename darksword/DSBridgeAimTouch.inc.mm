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
// Circuit breaker: set on the first failed factory call; dispatch stops
// (except one Ended attempt) until aim is toggled off and on again. A wedged
// RemoteCall must never be hammered at display rate.
static std::atomic<bool> g_dsAimFault(false);
static std::atomic<double> g_dsAimNextRetryAt(0.0); // CFAbsoluteTime backoff

static bool ds_ff_aim_enabled(void) {
    return g_dsAimEnabled.load(std::memory_order_acquire);
}
static float ds_ff_aim_fov_points(void) {
    float v = g_dsAimFovPoints.load(std::memory_order_acquire);
    return (v >= 40.0f && v <= 600.0f && isfinite(v)) ? v : 160.0f;
}
// Channel creation, bridge-queue confined (same queue/thread discipline
// as ds_finish_enable). Guarded so setter + ensure retries coalesce.
static std::atomic<bool> g_dsAimCreating(false);
static void ds_aim_request_channel_creation(void) {
    if (g_dsAimCreating.exchange(true, std::memory_order_acq_rel)) return;
    dispatch_async(ds_bridge_queue(), ^{
        @autoreleasepool {
            if (g_hudActive.load(std::memory_order_acquire) &&
                !(g_springBoard && g_springBoard.trojanMem &&
                  g_springBoard.pid > 1 &&
                  (!g_hostedSBPid || g_springBoard.pid == g_hostedSBPid))) {
                // Stale/dead channel: drop WITHOUT destroyRemoteCall (its
                // restore writes would target a dead SpringBoard).
                g_springBoard = nil;
                ds_reset_remote_symbol_cache();
                RemoteCall *proc = [[RemoteCall alloc]
                    initWithProcess:@"SpringBoard" useMigFilterBypass:NO];
                if (proc && proc.trojanMem && proc.pid > 1) {
                    g_springBoard = proc;
                    g_hostedSBPid = proc.pid;
                } else if (proc) {
                    @try { [proc destroyRemoteCall]; } @catch (__unused NSException *e) {}
                }
            }
            g_dsAimCreating.store(false, std::memory_order_release);
        }
    });
}

static void ds_ff_aim_set_enabled(bool v) {
    bool was = g_dsAimEnabled.exchange(v, std::memory_order_acq_rel);
    if (!v || was) return;
    // false -> true: re-arm the breaker and make sure the bridge-owned
    // SpringBoard channel exists (creation on ds_bridge_queue).
    g_dsAimFault.store(false, std::memory_order_release);
    g_dsAimNextRetryAt.store(0.0, std::memory_order_release);
    ds_aim_request_channel_creation();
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
static void ds_ff_aim_set_fov_points(float v) {
    if (!isfinite(v)) return;
    g_dsAimFovPoints.store(MIN(MAX(v, 40.0f), 600.0f), std::memory_order_release);
}
static void ds_ff_aim_set_speed(float v) {
    if (!isfinite(v)) return;
    g_dsAimSpeed.store(MIN(MAX(v, 0.02f), 1.0f), std::memory_order_release);
}

// Live diagnostics for the menu status line (lock-free).
// 1 = ready, 0 = idle, -stage = failed at stage:
// 1 nochannel 2 mmapCode 3 mmapData 4 write 5 mprotect 6 client
// 7 handFactory 8 fingerFactory
static std::atomic<int32_t> g_dsAimDbgChannel(0);
static std::atomic<int32_t> g_dsAimDbgFinger(0);
static std::atomic<uint64_t> g_dsAimDbgTarget(0);
static std::atomic<int32_t> g_dsAimDbgHidCount(0);
static std::atomic<int32_t> g_dsAimDbgX(-1); // last dispatched native coord *1000
static std::atomic<int32_t> g_dsAimDbgY(-1);

static void ds_ff_aim_debug_state(char *outBuf, size_t outCap) {
    if (!outBuf || outCap == 0) return;
    int32_t channel = g_dsAimDbgChannel.load(std::memory_order_acquire);
    int32_t finger = g_dsAimDbgFinger.load(std::memory_order_acquire);
    uint64_t target = g_dsAimDbgTarget.load(std::memory_order_acquire);
    int32_t hid = g_dsAimDbgHidCount.load(std::memory_order_acquire);
    char chBuf[16];
    if (channel > 0) snprintf(chBuf, sizeof(chBuf), "ok");
    else if (channel < 0) snprintf(chBuf, sizeof(chBuf), "f%d", -channel);
    else snprintf(chBuf, sizeof(chBuf), "idle");
    int32_t dbgX = g_dsAimDbgX.load(std::memory_order_acquire);
    int32_t dbgY = g_dsAimDbgY.load(std::memory_order_acquire);
    snprintf(outBuf, outCap, "AIM CH:%s F:%d T:%d HID:%d XY:%d,%d",
             chBuf, finger, target ? 1 : 0, hid, dbgX, dbgY);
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
        g_dsAimEnabled.store(loadBool(@"ff_aim_enabled_v2", false), std::memory_order_release);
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
extern "C" uint64_t nativestrip(uint64_t address); // TaskRop/pac.m

extern "C" {
IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);
IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef allocator, uint64_t timeStamp,
                                             uint32_t type, uint32_t index, uint32_t identity,
                                             uint32_t eventMask, uint32_t buttonMask,
                                             double x, double y, double z,
                                             double tipPressure, double barrelPressure,
                                             Boolean range, Boolean touch, uint32_t options);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEventWithQuality(CFAllocatorRef allocator, uint64_t timeStamp,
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

// Channel state. Aim NEVER creates or destroys a RemoteCall itself: the
// only channel is g_springBoard, owned by ds_bridge_queue(). Aim dispatch
// runs on its own queue; RemoteCall serializes internally
// (doRemoteCallStableWithTimeout lock), so the two queues can never
// interleave on the trojan thread. (An earlier build created a second
// channel from the aim queue while the bridge channel was alive; two
// hijacked trojan threads in SpringBoard wedged it hard enough to require
// a reboot. The build after that put dispatch on ds_bridge_queue itself,
// which froze the ESP reader + HUD exit behind wedged calls. Neither.)
static RemoteCall *g_dsAimProc = nil; // cached g_springBoard generation
static pid_t g_dsAimProcPid = 0;
static uint64_t g_dsAimGadgetPage = 0; // RX, planted once per SB generation
static uint64_t g_dsAimDataPage = 0;   // RW arg block
static uint64_t g_dsAimSBClient = 0;   // IOHIDEventSystemClientRef in SB

// Dedicated serial queue for aim dispatch. NEVER ds_bridge_queue(): that
// queue also runs ds_ff_tick (the ESP snapshot publisher) and the HUD
// enable/disable handlers — one wedged remote call there froze the ESP
// and made the exit button dead. RemoteCall itself is now serialized
// process-wide inside doRemoteCallStableWithTimeout, so this queue can
// safely share the bridge-owned channel.
static dispatch_queue_t ds_aim_queue(void) {
    static dispatch_queue_t queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.huami.darkpubg.aimtouch",
                                      DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void ds_aim_reset_channel_cache(void) {
    g_dsAimProc = nil;
    g_dsAimProcPid = 0;
    g_dsAimGadgetPage = 0;
    g_dsAimDataPage = 0;
    g_dsAimSBClient = 0;
}

static BOOL ds_aim_write_remote(RemoteCall *proc, uint64_t dst,
                                const void *src, uint64_t size);

static BOOL ds_aim_fail(CFAbsoluteTime now, int32_t stage) {
    ds_aim_reset_channel_cache();
    g_dsAimDbgChannel.store(-stage, std::memory_order_release);
    g_dsAimNextRetryAt.store(now + 5.0, std::memory_order_release);
    return NO;
}

static BOOL ds_aim_ensure_channel(void) {
    // Runs on the aim queue only.
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now < g_dsAimNextRetryAt.load(std::memory_order_acquire)) return NO;

    RemoteCall *proc = g_springBoard;
    if (!proc || !proc.trojanMem || proc.pid <= 1) {
        // No channel (e.g. HUD was enabled with aim off and it was torn
        // down): back off instead of retrying every frame. Toggling aim
        // off/on creates the channel on the bridge queue (see setter).
        g_dsAimDbgChannel.store(-1, std::memory_order_release);
        g_dsAimNextRetryAt.store(now + 5.0, std::memory_order_release);
        ds_aim_request_channel_creation();
        return NO;
    }
    if (g_dsAimProc == proc && g_dsAimProcPid == proc.pid && g_dsAimSBClient) {
        g_dsAimDbgChannel.store(1, std::memory_order_release);
        return YES;
    }
    // New SpringBoard generation: forget gadget/client from the dead process.
    ds_aim_reset_channel_cache();
    g_dsAimProc = proc;
    g_dsAimProcPid = proc.pid;

    const uint64_t rwProt = (uint64_t)(PROT_READ | PROT_WRITE);
    const uint64_t mapFlags = (uint64_t)(MAP_PRIVATE | MAP_ANON);
    uint64_t codePage = DSRemoteArbCallWithTimeout(5, proc, mmap,
        (uint64_t)0, (uint64_t)0x1000, rwProt, mapFlags, (uint64_t)-1, (uint64_t)0);
    if (!codePage || codePage == UINT64_MAX) return ds_aim_fail(now, 2);
    uint64_t dataPage = DSRemoteArbCallWithTimeout(5, proc, mmap,
        (uint64_t)0, (uint64_t)0x1000, rwProt, mapFlags, (uint64_t)-1, (uint64_t)0);
    if (!dataPage || dataPage == UINT64_MAX) return ds_aim_fail(now, 3);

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
    if (!ds_aim_write_remote(proc, codePage, insns, sizeof(insns))) return ds_aim_fail(now, 4);
    uint64_t protRet = DSRemoteArbCallWithTimeout(5, proc, mprotect,
        codePage, (uint64_t)0x1000, (uint64_t)(PROT_READ | PROT_EXEC));
    if (protRet != 0) {
        // W^X refused RW->RX: try an RX anonymous mapping directly, then
        // write the gadget through the kernel write path.
        const uint64_t rxProt = (uint64_t)(PROT_READ | PROT_EXEC);
        uint64_t rxPage = DSRemoteArbCallWithTimeout(5, proc, mmap,
            (uint64_t)0, (uint64_t)0x1000, rxProt, mapFlags, (uint64_t)-1, (uint64_t)0);
        if (!rxPage || rxPage == UINT64_MAX ||
            !ds_aim_write_remote(proc, rxPage, insns, sizeof(insns))) {
            return ds_aim_fail(now, 5);
        }
        codePage = rxPage;
    }
    g_dsAimGadgetPage = codePage;
    g_dsAimDataPage = dataPage;

    uint64_t client = DSRemoteArbCallWithTimeout(5, proc,
        IOHIDEventSystemClientCreate, (uint64_t)0);
    if (!client) return ds_aim_fail(now, 6);
    g_dsAimSBClient = client;
    g_dsAimDbgChannel.store(1, std::memory_order_release);
    return YES;
}

static void ds_aim_trip_breaker(int32_t stage) {
    g_dsAimFault.store(true, std::memory_order_release);
    ds_aim_reset_channel_cache();
    g_dsAimDbgChannel.store(-stage, std::memory_order_release);
    g_dsAimNextRetryAt.store(CFAbsoluteTimeGetCurrent() + 5.0,
                             std::memory_order_release);
}

// Write to a remote page that may not be in the shmem cache: direct write
// first; on failure stage through the (always cached) trojanMem text
// scratch at +0x1000 and memcpy inside SpringBoard.
static BOOL ds_aim_write_remote(RemoteCall *proc, uint64_t dst,
                                const void *src, uint64_t size) {
    if (!proc || !dst || !src || !size || size > 0x800) return NO;
    if ([proc remote_write:dst from:src size:size]) return YES;
    uint64_t scratch = proc.trojanMem + 0x1000;
    if (![proc remote_write:scratch from:src size:size]) return NO;
    uint64_t ret = DSRemoteArbCallWithTimeout(2, proc, memcpy, dst, scratch, size);
    return ret == dst;
}

// Call a factory in SpringBoard with FP arguments via the planted gadget.
static uint64_t ds_aim_call_fp(RemoteCall *proc, void *fnPointer,
                                const uint64_t xargs[8], const double dargs[10],
                                uint64_t stack0, uint64_t stack1) {
    DSAimRemoteArgs args = {};
    for (int i = 0; i < 8; i++) args.x[i] = xargs[i];
    for (int i = 0; i < 10; i++) args.d[i] = dargs[i];
    // Strip the local PAC signature: the remote `br` does not authenticate.
    args.target = nativestrip((uint64_t)fnPointer);
    args.stack[0] = stack0;
    args.stack[1] = stack1;
    if (!ds_aim_write_remote(proc, g_dsAimDataPage, &args, sizeof(args))) return 0;
    return DSRemoteArbCallWithTimeout(2, proc, (void *)g_dsAimGadgetPage,
                                      g_dsAimDataPage);
}

// Set a float-typed HID field through its integer overlay (the factories'
// FP arguments cannot be set by RemoteCall; SetIntegerValue is int-only).
static void ds_aim_set_field_double(RemoteCall *proc, uint64_t event,
                                    uint32_t field, double value) {
    uint64_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    DSRemoteArbCallWithTimeout(2, proc, IOHIDEventSetIntegerValue,
                               event, (uint64_t)field, bits);
}

enum {
    kDSAimFieldX = 0, kDSAimFieldY = 1, kDSAimFieldZ = 2,
    kDSAimFieldPressure = 10, kDSAimFieldAuxPressure = 11,
    kDSAimFieldTwist = 12, kDSAimFieldQuality = 17,
    kDSAimFieldDensity = 18, kDSAimFieldIrregularity = 19,
    kDSAimFieldMajorRadius = 20, kDSAimFieldMinorRadius = 21,
};

// Runs on the aim queue. x/y: points in the HUD window's coordinate
// space (origin top-left), which is what BackBoard's digitizer consumes.
static void ds_aim_remote_dispatch(DSAimTouchPhase phase, double x, double y) {
    // Breaker tripped: only a single Ended attempt is allowed through.
    if (g_dsAimFault.load(std::memory_order_acquire) &&
        phase != DSAimTouchPhaseEnded) {
        return;
    }
    if (!ds_aim_ensure_channel()) return;
    RemoteCall *proc = g_dsAimProc;

    // AbsoluteTime{hi,lo} packed little-endian into one register:
    // bits[31:0]=hi, bits[63:32]=lo (previous build swapped them).
    uint64_t abNow = mach_absolute_time();
    uint64_t ts = (uint64_t)(uint32_t)(abNow >> 32) |
                  ((uint64_t)(uint32_t)abNow << 32);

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
    BOOL directPath = NO;
    BOOL gadgetFaulted = proc.lastError && proc.lastError.length > 0;
    if (!hand) {
        // Gadget path failed (trap or NULL): fall back to a direct call
        // (integer args only), then fix the FP-typed fields afterwards.
        hand = DSRemoteArbCallWithTimeout(2, proc, IOHIDEventCreateDigitizerEvent,
            (uint64_t)0, ts, (uint64_t)kDSAimDigitizerTransducerHand,
            (uint64_t)0, (uint64_t)0, (uint64_t)kDSAimDigitizerEventTouch,
            (uint64_t)0, (uint64_t)0, (uint64_t)1, (uint64_t)0);
        directPath = hand != 0;
    }
    if (!hand) {
        // Both paths failed: trip the breaker (70=trap, 71=NULL factory).
        ds_aim_trip_breaker(gadgetFaulted ? 70 : 71);
        return;
    }
    if (directPath) {
        const uint32_t base = 11u << 16;
        ds_aim_set_field_double(proc, hand, base + kDSAimFieldX, 0.0);
        ds_aim_set_field_double(proc, hand, base + kDSAimFieldY, 0.0);
        ds_aim_set_field_double(proc, hand, base + kDSAimFieldZ, 0.0);
        ds_aim_set_field_double(proc, hand, base + kDSAimFieldPressure, 0.0);
        ds_aim_set_field_double(proc, hand, base + kDSAimFieldAuxPressure, 0.0);
    }
    DSRemoteArbCallWithTimeout(2, proc, IOHIDEventSetIntegerValue,
                               hand, (uint64_t)kDSAimHIDFieldDisplayIntegrated, (uint64_t)1);

    const uint64_t fingerX[8] = { 0, ts, kDSAimFingerIndex, kDSAimFingerIdentity,
                                  mask, touching, touching, 0 };
    const double fingerD[10] = { x, y, 0, 0, 0, 5.0, 5.0, 1.0, 1.0, 1.0 };
    uint64_t finger = directPath ? 0 : ds_aim_call_fp(proc,
        (void *)IOHIDEventCreateDigitizerFingerEventWithQuality,
        fingerX, fingerD, 0, 0);
    BOOL fingerGadgetFaulted = proc.lastError && proc.lastError.length > 0;
    if (!finger) {
        // Direct path (integer args only), fields fixed afterwards.
        finger = DSRemoteArbCallWithTimeout(2, proc,
            IOHIDEventCreateDigitizerFingerEventWithQuality,
            (uint64_t)0, ts, (uint64_t)kDSAimFingerIndex,
            (uint64_t)kDSAimFingerIdentity, (uint64_t)mask,
            touching, touching, (uint64_t)0);
        if (finger) {
            const uint32_t base = 11u << 16;
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldX, x);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldY, y);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldZ, 0.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldPressure, 0.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldTwist, 0.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldMajorRadius, 5.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldMinorRadius, 5.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldQuality, 1.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldDensity, 1.0);
            ds_aim_set_field_double(proc, finger, base + kDSAimFieldIrregularity, 1.0);
        }
    }
    if (!finger) {
        // Finger factory failed: release the hand we already created, trip
        // the breaker, and stop. Never dispatch a finger-less hand event.
        DSRemoteArbCallWithTimeout(2, proc, CFRelease, hand);
        ds_aim_trip_breaker(fingerGadgetFaulted ? 80 : 81);
        return;
    }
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
    g_dsAimDbgHidCount.fetch_add(1, std::memory_order_release);
    if (phase == DSAimTouchPhaseEnded) {
        g_dsAimFault.store(false, std::memory_order_release);
    }
}

// Enqueue only: the state machine runs on the display thread and must never
// block on RemoteCall exception round-trips.
static std::atomic<bool> g_dsAimBusy(false);

static void ds_aim_dispatch_touch(DSAimTouchPhase phase, CGPoint point) {
    // Coalesce Moved: the state machine integrates the finger position, so a
    // skipped intermediate event is re-sent at the latest absolute position.
    if (phase == DSAimTouchPhaseMoved &&
        g_dsAimBusy.load(std::memory_order_acquire)) {
        return;
    }
    g_dsAimDbgX.store((int32_t)lround(point.x * 1000.0),
                      std::memory_order_release);
    g_dsAimDbgY.store((int32_t)lround(point.y * 1000.0),
                      std::memory_order_release);
    g_dsAimBusy.store(true, std::memory_order_release);
    dispatch_async(ds_aim_queue(), ^{
        ds_aim_remote_dispatch(phase, point.x, point.y);
        g_dsAimBusy.store(false, std::memory_order_release);
    });
}

// Convert an ESP-layer point to BackBoard digitizer coordinates:
// normalized 0..1 in the device-native (portrait) frame, the same frame
// hardware digitizer events arrive in. The ESP layer is landscape-swapped,
// so undo that rotation per interface orientation:
//   LandscapeRight: native = (v, 1-u)
//   LandscapeLeft:  native = (1-v, u)
// (Dispatching raw window points or raw landscape-normalized coords puts
// the finger at a clamped corner / mirrored edge, where the game ignores
// it — exactly the "HID counting but nothing happens" symptom.)
static CGPoint ds_ff_aim_layer_to_native(CGPoint layerPos, CGSize bounds) {
    if (bounds.width <= 0 || bounds.height <= 0) return CGPointZero;
    double u = MIN(MAX(layerPos.x / bounds.width, 0.0), 1.0);
    double v = MIN(MAX(layerPos.y / bounds.height, 0.0), 1.0);
    UIInterfaceOrientation o = ds_active_orientation();
    if (o == UIInterfaceOrientationLandscapeRight) {
        return CGPointMake(v, 1.0 - u);
    }
    if (o == UIInterfaceOrientationLandscapeLeft) {
        return CGPointMake(1.0 - v, u);
    }
    return CGPointMake(u, v);
}

#pragma mark - Aim Touch state machine (performAimUpdate equivalent)

typedef struct {
    bool fingerDown;
    uint64_t lockedPlayer;
    CGPoint fingerLayerPos;  // points, ESP layer space (state machine)
    CGPoint fingerNativePos; // normalized device-native (last dispatched)
    CGPoint anchorPos;       // layer space, rest position per lock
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
    os_unfair_lock_lock(&g_dsAimLock);
    wasDown = g_dsAimState.fingerDown;
    pos = g_dsAimState.fingerNativePos;
    g_dsAimState.fingerDown = false;
    os_unfair_lock_unlock(&g_dsAimLock);
    g_dsAimDbgFinger.store(0, std::memory_order_release);
    if (wasDown) {
        ds_aim_dispatch_touch(DSAimTouchPhaseEnded, pos);
    }
}

// cancelAimTouch: full reset (finger up + drop lock). The SpringBoard
// channel is bridge-owned and intentionally left alive for the HUD
// lifecycle; destroying it from here raced ds_finish_enable/disable.
static void ds_ff_aim_cancel(void) {
    ds_ff_aim_cancel_touch_only();
    os_unfair_lock_lock(&g_dsAimLock);
    ds_aim_state_reset_locked();
    os_unfair_lock_unlock(&g_dsAimLock);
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

// Runs every hosted display tick. players/count are the same snapshot the
// ESP draws; bounds is the ESP layer size in points (landscape-swapped while
// landscape). All coordinates here are layer space; only the virtual finger's
// final position is converted to window space before dispatch.
static void ds_ff_aim_tick(const DSFFProjectedPlayer *players, int count, CGSize bounds) {
    ds_ff_aim_load_defaults_once();

    if (!ds_ff_aim_enabled()) {
        ds_ff_aim_cancel_touch_only();
        return;
    }
    if (!players || count < 0) count = 0;
    if (count > kDSFFMaxPlayers) count = kDSFFMaxPlayers;
    if (bounds.width <= 0 || bounds.height <= 0) {
        ds_ff_aim_cancel_touch_only();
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
    // to crosshair inside FOV.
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
    g_dsAimDbgTarget.store(targetIdx >= 0 ? players[targetIdx].playerPtr : 0,
                           std::memory_order_release);
    if (targetIdx < 0) {
        // No target: keep the finger down stationary for a 250ms grace
        // window (snapshot hiccup), then release like cancelAimTouchOnly.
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
    float errX = tu * width - cx;
    float errY = tv * height - cy;

    os_unfair_lock_lock(&g_dsAimLock);
    DSAimTouchState &st = g_dsAimState;
    st.lockedPlayer = target.playerPtr;
    st.lockLostAt = 0;
    if (!st.fingerDown) {
        // Rest the virtual finger on the right-side swipe area, clear of
        // the fire button: 80% across, mid-height. Anchor resets per lock.
        st.anchorPos = CGPointMake(width * 0.80f, height * 0.52f);
        st.fingerLayerPos = st.anchorPos;
        st.fingerNativePos = ds_ff_aim_layer_to_native(st.anchorPos, bounds);
        st.fingerDown = true;
        CGPoint down = st.fingerNativePos;
        os_unfair_lock_unlock(&g_dsAimLock);
        g_dsAimDbgFinger.store(1, std::memory_order_release);
        ds_aim_dispatch_touch(DSAimTouchPhaseBegan, down);
        return;
    }

    // Drag the finger by the smoothed error. Game sensitivity scales the
    // pixel drag into camera rotation; speed is the smoothing factor.
    float stepX = errX * speed;
    float stepY = errY * speed;
    const float kMaxStep = 28.0f;
    float stepLen = sqrtf(stepX * stepX + stepY * stepY);
    if (stepLen > kMaxStep && stepLen > 0) {
        stepX *= kMaxStep / stepLen;
        stepY *= kMaxStep / stepLen;
    }
    CGPoint next = CGPointMake(st.fingerLayerPos.x + stepX,
                               st.fingerLayerPos.y + stepY);

    // Clamp inside a 150pt zone around the anchor so a hard lock can never
    // drag the finger onto the fire / ADS buttons.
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

    CGPoint native = ds_ff_aim_layer_to_native(next, bounds);
    float movedLen = hypotf((float)(native.x - st.fingerNativePos.x),
                            (float)(native.y - st.fingerNativePos.y)) *
                     MIN(width, height);
    st.fingerLayerPos = next;
    st.fingerNativePos = native;
    os_unfair_lock_unlock(&g_dsAimLock);

    if (movedLen >= 0.5f) {
        ds_aim_dispatch_touch(DSAimTouchPhaseMoved, native);
    }
}

// Called once per display-link tick from DSBridgeESP.inc.mm. Aim runs at
// display rate, independent of how often the ESP snapshot is published.
static void ds_hosted_aim_frame(void) {
    // Cheap exit first: when aim is off this runs every display tick and
    // must stay a single atomic load (no snapshot copy, no lock).
    ds_ff_aim_load_defaults_once();
    if (!ds_ff_aim_enabled()) return;
    if (!g_hostedLayer) return;
    CGSize bounds = g_hostedLayer.bounds.size;
    if (g_hostedMenuExpanded ||
        !UIInterfaceOrientationIsLandscape(ds_active_orientation()) ||
        bounds.width <= 0 || bounds.height <= 0) {
        ds_ff_aim_cancel_touch_only();
        return;
    }
    DSFFProjectedPlayer players[kDSFFMaxPlayers];
    uint64_t epoch = 0;
    int totalEnemyCount = 0;
    int count = ds_ff_copy_projected_players(players, &epoch, &totalEnemyCount);
    if (count < 0) count = 0;
    if (count > kDSFFMaxPlayers) count = kDSFFMaxPlayers;
    ds_ff_aim_tick(players, count, bounds);
}
