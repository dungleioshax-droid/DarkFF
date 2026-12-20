// DSBridgeFreeFire.inc.mm
// Free Fire (Unity IL2CPP, UnityFramework) external memory reader.
// Offsets verified against DUMPFF/dump.cs, DUMPFF/il2cpp.h, and DUMPFF/script.json.
// Included by DSBridge.mm after DSBridgeESP.inc.mm.

#pragma mark - Free Fire metadata (from DUMPFF)

extern "C" int proc_regionfilename(pid_t pid, uint64_t address,
                                    void *buffer, uint32_t buffersize);

static const char * const kDSFFTargetProcessNames[] = {
    "freefireth",
    "freefiremax",
    "FreeFire",
    "FreeFireMAX",
    "freefire",
    "com.dts.freefireth",
    "com.dts.freefiremax",
};

// DUMPFF/script.json: "COW.GameFacade_TypeInfo" -> Address: 195098024 (0x0BA0F5A8)
static const uint64_t kDSFFGameFacadeTypeInfoRva = 0x0BA0F5A8ULL;
// DUMPFF/il2cpp.h: Il2CppClass.static_fields offset
static const uint64_t kDSFFIl2CppStaticFieldsOffset = 0xB8ULL;
// COW.GameFacade static fields
static const uint64_t kDSFFGameFacadeCurrentGameOffset = 0x00ULL;
static const uint64_t kDSFFGameFacadeCurrentMatchGameOffset = 0x08ULL;
// COW.MatchGame instance fields
static const uint64_t kDSFFMatchGameMatchOffset = 0x90ULL;
static const uint64_t kDSFFMatchGameCameraMgrOffset = 0xE0ULL;
// COW.GamePlay.CameraControllerManager instance fields
static const uint64_t kDSFFCameraMgrMainCameraOffset = 0x20ULL;
static const uint64_t kDSFFCameraMgrFallbackCameraOffset = 0x28ULL;
// COW.GamePlay.HGLGCJPLLHH (Match) instance fields
static const uint64_t kDSFFMatchLocalPlayerOffset = 0xD8ULL;
static const uint64_t kDSFFMatchLocalPlayerIdOffset = 0xE0ULL;
static const uint64_t kDSFFMatchPlayersByIdDictOffset = 0x128ULL;
static const uint64_t kDSFFMatchPlayersByByteDictOffset = 0x148ULL;
static const uint64_t kDSFFMatchPlayerListOffset = 0x158ULL;
static const uint64_t kDSFFMatchTeamsByByteDictOffset = 0x180ULL; // KAEFOOJEJLP: Dictionary<byte, MatchTeam>
// COW.GamePlay.MatchTeam instance fields
static const uint64_t kDSFFMatchTeamPlayersDict1Offset = 0x88ULL; // JFNFNLGEFGD: Dictionary<HMGPJFPFGNN, Player>
static const uint64_t kDSFFMatchTeamPlayersDict2Offset = 0x90ULL; // DLAEFFPGHCI: Dictionary<HMGPJFPFGNN, Player>
static const uint64_t kDSFFMatchTeamPlayersDict3Offset = 0xA0ULL; // HDKADNJMHPB: Dictionary<HMGPJFPFGNN, Player>
// UnityEngine.Object / System.String / GCommon.TransformNode
static const uint64_t kDSFFUnityObjectCachedPtrOffset = 0x10ULL;
static const uint64_t kDSFFTransformNodeTransformOffset = 0x10ULL;
static const uint64_t kDSFFStringLengthOffset = 0x10ULL;
static const uint64_t kDSFFStringFirstCharOffset = 0x14ULL;
// GCommon.Entity / ReplicationEntity / COW.GamePlay.Player
static const uint64_t kDSFFEntityRecycleOffset = 0x28ULL;
static const uint64_t kDSFFEntityCachedTransformNodeDicOffset = 0x48ULL; // Dictionary<string, ITransformNode>
static const uint64_t kDSFFEntityCachedTransformOffset = 0x58ULL;
static const uint64_t kDSFFEntityPRIDataPoolOffset = 0x70ULL;
static const uint64_t kDSFFPlayerIdStructOffset = 0x480ULL;
static const uint64_t kDSFFPlayerIdTeamIdSubOffset = 0x04ULL;
static const uint64_t kDSFFPlayerNickNameOffset = 0x508ULL;
static const uint64_t kDSFFPlayerOriginalNickNameOffset = 0x510ULL;
static const uint64_t kDSFFPlayerIsClientBotOffset = 0x518ULL;
static const uint64_t kDSFFPlayerHeadNodeOffset = 0x718ULL;
static const uint64_t kDSFFPlayerHipNodeOffset = 0x720ULL;
// GCommon.ReplicationDataPool / ReplicationDataPoolUnsafe
static const uint64_t kDSFFDataPoolDatasOffset = 0x10ULL;
static const uint64_t kDSFFDataPoolMaxVarCountOffset = 0x18ULL;
static const uint64_t kDSFFReplicationDataValueOffset = 0x18ULL;
// ELEDMAJOCEG (Player PRI indices)
static const uint32_t kDSFFPriCurHpIndex = 0;
static const uint32_t kDSFFPriMaxHpIndex = 1;
static const uint32_t kDSFFPriStatusIndex = 11;
static const uint32_t kDSFFPriFactionIdIndex = 34;
static const uint32_t kDSFFPriIsKnockDownIndex = 265;
// Unity native Transform internals (iOS arm64)
static const uint64_t kDSFFNativeTransformAccessOffset = 0x38ULL;
static const uint64_t kDSFFTransformHierarchyLocalTransformsOffset = 0x18ULL;
static const uint64_t kDSFFTransformHierarchyParentIndicesOffset = 0x20ULL;

// Managed IL2CPP array/list/dictionary offsets (64-bit, Il2CppObject = 0x10)
static const uint64_t kDSFFArrayLengthOffset = 0x18ULL;
static const uint64_t kDSFFArrayDataOffset = 0x20ULL;
static const uint64_t kDSFFListItemsOffset = 0x10ULL;
static const uint64_t kDSFFListSizeOffset = 0x18ULL;
static const uint64_t kDSFFDictEntriesOffset = 0x18ULL;
static const uint64_t kDSFFDictCountOffset = 0x20ULL;

typedef struct {
    float x, y, z;
} DSFFVec3;

typedef struct {
    float x, y, z, w;
} DSFFVec4;

typedef struct {
    DSFFVec4 pos;
    DSFFVec4 rot;
    DSFFVec4 scale;
} DSFFUnityTRS; // 48 bytes

// Runtime state (bridge-queue confined unless atomic/locked)
static uint64_t g_dsffProc = 0;
static uint32_t g_dsffPid = 0;
static uint64_t g_dsffVmMap = 0;
static uint64_t g_dsffUnityFrameworkBase = 0;
static dispatch_source_t g_dsffProcWatcher = nil;
static CFAbsoluteTime g_dsffNextAttach = 0;
static bool g_dsffRegionsReady = false;
static uint64_t g_dsffCachedNativeCamera = 0;
static uint64_t g_dsffCameraMatrixOffset = 0x100ULL;
static bool g_dsffCameraMatrixIsPair = false;
static bool g_dsffCameraMatrixTransposed = false;
static bool g_dsffCameraMatrixVerifiedWithLocal = false;
static bool g_dsffCameraMatrixDetected = false;
static uint64_t g_dsffMatchEpoch = 1;
static uint64_t g_dsffLastMatchPtr = 0;

// Diagnostic status (written by bridge queue, read by menu on main thread)
static os_unfair_lock g_dsffStatusLock = OS_UNFAIR_LOCK_INIT;
static char g_dsffStatusBuf[128] = "Waiting for Free Fire...";

static void ds_ff_set_status(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void ds_ff_set_status(const char *fmt, ...) {
    char tmp[128] = {};
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    os_unfair_lock_lock(&g_dsffStatusLock);
    strlcpy(g_dsffStatusBuf, tmp, sizeof(g_dsffStatusBuf));
    os_unfair_lock_unlock(&g_dsffStatusLock);
}

static void ds_ff_copy_status(char *outBuf, size_t outCap) {
    if (!outBuf || outCap == 0) return;
    os_unfair_lock_lock(&g_dsffStatusLock);
    strlcpy(outBuf, g_dsffStatusBuf, outCap);
    os_unfair_lock_unlock(&g_dsffStatusLock);
}

// Shared projected player snapshot (written by bridge queue, read by main thread)
static os_unfair_lock g_dsffSnapshotLock = OS_UNFAIR_LOCK_INIT;
static DSFFProjectedPlayer g_dsffProjectedPlayers[kDSFFMaxPlayers] = {};
static int g_dsffProjectedPlayerCount = 0;
static uint64_t g_dsffPublishedEpoch = 0;
static std::atomic<bool> g_dsffHasSource(false);

// ESP feature settings (atomics, driven by DSESPMenuViewController)
static std::atomic<bool> g_dsffEspEnabled(true);
static std::atomic<bool> g_dsffEspBox(true);
static std::atomic<bool> g_dsffEspLine(true);
static std::atomic<bool> g_dsffEspHealth(true);
static std::atomic<bool> g_dsffEspNameDist(true);
static std::atomic<bool> g_dsffEspShowBots(true);
static std::atomic<bool> g_dsffEspSkeleton(true);

static bool ds_ff_esp_enabled(void) {
    return g_dsffEspEnabled.load(std::memory_order_acquire);
}
static bool ds_ff_esp_box_enabled(void) {
    return g_dsffEspBox.load(std::memory_order_acquire);
}
static bool ds_ff_esp_line_enabled(void) {
    return g_dsffEspLine.load(std::memory_order_acquire);
}
static bool ds_ff_esp_health_enabled(void) {
    return g_dsffEspHealth.load(std::memory_order_acquire);
}
static bool ds_ff_esp_name_dist_enabled(void) {
    return g_dsffEspNameDist.load(std::memory_order_acquire);
}
static bool ds_ff_esp_show_bots_enabled(void) {
    return g_dsffEspShowBots.load(std::memory_order_acquire);
}
static bool ds_ff_esp_skeleton_enabled(void) {
    return g_dsffEspSkeleton.load(std::memory_order_acquire);
}

static void ds_ff_esp_set_enabled(bool v) {
    g_dsffEspEnabled.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_box(bool v) {
    g_dsffEspBox.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_line(bool v) {
    g_dsffEspLine.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_health(bool v) {
    g_dsffEspHealth.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_name_dist(bool v) {
    g_dsffEspNameDist.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_show_bots(bool v) {
    g_dsffEspShowBots.store(v, std::memory_order_release);
}
static void ds_ff_esp_set_skeleton(bool v) {
    g_dsffEspSkeleton.store(v, std::memory_order_release);
}

static inline bool ds_ff_valid(uint64_t address) {
    return ds_debug_user_address(address);
}

static bool ds_ff_read(uint64_t address, void *buffer, size_t size) {
    if (!g_dsffVmMap || !ds_ff_valid(address) || !buffer || size == 0) return false;
    return ds_debug_read_bytes(g_dsffVmMap, address, buffer, size) ? true : false;
}

static uint64_t ds_ff_read_ptr(uint64_t address) {
    uint64_t value = 0;
    if (!ds_ff_read(address, &value, sizeof(value))) return 0;
    return value;
}

static int32_t ds_ff_read_i32(uint64_t address, int32_t fallback = 0) {
    int32_t value = fallback;
    if (!ds_ff_read(address, &value, sizeof(value))) return fallback;
    return value;
}

static uint32_t ds_ff_read_u32(uint64_t address, uint32_t fallback = 0) {
    uint32_t value = fallback;
    if (!ds_ff_read(address, &value, sizeof(value))) return fallback;
    return value;
}

static uint8_t ds_ff_read_u8(uint64_t address, uint8_t fallback = 0) {
    uint8_t value = fallback;
    if (!ds_ff_read(address, &value, sizeof(value))) return fallback;
    return value;
}

static void ds_ff_clear_published(void) {
    os_unfair_lock_lock(&g_dsffSnapshotLock);
    g_dsffProjectedPlayerCount = 0;
    g_dsffPublishedEpoch = ++g_dsffMatchEpoch;
    os_unfair_lock_unlock(&g_dsffSnapshotLock);
    g_dsffHasSource.store(false, std::memory_order_release);
}

static void ds_ff_clear_live_before_unmap(void) {
    ds_ff_clear_published();
    g_dsffCachedNativeCamera = 0;
    g_dsffCameraMatrixDetected = false;
    g_dsffCameraMatrixVerifiedWithLocal = false;
}

static void ds_ff_stop_proc_watcher(void) {
    if (g_dsffProcWatcher) {
        dispatch_source_cancel(g_dsffProcWatcher);
        g_dsffProcWatcher = nil;
    }
}

static void ds_ff_detach(bool targetAlive) {
    ds_ff_stop_proc_watcher();
    ds_ff_clear_published();
    ds_debug_shmem_release_owner(DSDebugShmemOwner::FreeFire, targetAlive ? YES : NO);
    g_dsffProc = 0;
    g_dsffPid = 0;
    g_dsffVmMap = 0;
    g_dsffUnityFrameworkBase = 0;
    g_dsffRegionsReady = false;
    g_dsffCachedNativeCamera = 0;
    g_dsffCameraMatrixDetected = false;
    g_dsffCameraMatrixVerifiedWithLocal = false;
    g_dsffLastMatchPtr = 0;
    ds_ff_set_status("Waiting for Free Fire...");
}

static void ds_ff_overlay_reset(void) {
    ds_ff_clear_published();
}

static bool ds_ff_has_render_source(void) {
    return g_dsffHasSource.load(std::memory_order_acquire);
}

static int ds_ff_copy_projected_players(DSFFProjectedPlayer out[kDSFFMaxPlayers],
                                        uint64_t *epochOut) {
    if (!out) return -1;
    os_unfair_lock_lock(&g_dsffSnapshotLock);
    int count = MIN(MAX(g_dsffProjectedPlayerCount, 0), kDSFFMaxPlayers);
    if (count > 0) {
        memcpy(out, g_dsffProjectedPlayers, sizeof(DSFFProjectedPlayer) * (size_t)count);
    }
    if (epochOut) *epochOut = g_dsffPublishedEpoch;
    os_unfair_lock_unlock(&g_dsffSnapshotLock);
    return count;
}

static void ds_ff_watch_target_pid(uint32_t pid) {
    ds_ff_stop_proc_watcher();
    if (!pid) return;
    g_dsffProcWatcher = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, ds_bridge_queue());
    if (!g_dsffProcWatcher) return;
    dispatch_source_set_event_handler(g_dsffProcWatcher, ^{
        if (g_dsffPid == pid) {
            ds_ff_detach(false);
        }
    });
    dispatch_resume(g_dsffProcWatcher);
}

// Identify UnityFramework Mach-O dylib by inspecting LC_ID_DYLIB in memory.
static BOOL ds_ff_is_unity_framework_header(uint64_t vmMap, uint64_t base) {
    struct mach_header_64 header = {};
    if (!ds_debug_read_bytes(vmMap, base, &header, sizeof(header)) ||
        header.magic != MH_MAGIC_64 ||
        header.filetype != MH_DYLIB ||
        header.ncmds == 0 || header.ncmds > 512 ||
        header.sizeofcmds == 0 || header.sizeofcmds > (32U * 1024U)) {
        return NO;
    }

    std::vector<uint8_t> commands(header.sizeofcmds);
    if (!ds_debug_read_bytes(vmMap, base + sizeof(header),
                             commands.data(), commands.size())) {
        return NO;
    }

    size_t cursor = 0;
    for (uint32_t i = 0; i < header.ncmds; i++) {
        if (cursor + sizeof(struct load_command) > commands.size()) return NO;
        const struct load_command *lc =
            (const struct load_command *)(commands.data() + cursor);
        if (lc->cmdsize < sizeof(struct load_command) ||
            cursor + lc->cmdsize > commands.size()) {
            return NO;
        }
        if (lc->cmd == LC_ID_DYLIB && lc->cmdsize >= sizeof(struct dylib_command)) {
            const struct dylib_command *dc = (const struct dylib_command *)lc;
            uint32_t nameOff = dc->dylib.name.offset;
            if (nameOff < lc->cmdsize) {
                size_t maxLen = lc->cmdsize - nameOff;
                const char *namePtr = (const char *)lc + nameOff;
                std::string dylibName(namePtr, strnlen(namePtr, maxLen));
                if (dylibName.find("UnityFramework") != std::string::npos) {
                    return YES;
                }
            }
            return NO;
        }
        cursor += lc->cmdsize;
    }
    return NO;
}

static uint64_t ds_ff_find_unity_framework_base(uint64_t vmMap, uint32_t pid) {
    std::vector<DSDebugVMRegion> regions;
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    regions = g_debugVMRegions;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);

    // First pass: check proc_regionfilename if available (very fast).
    char pathBuf[1024];
    for (const DSDebugVMRegion &region : regions) {
        if (region.end - region.start < 0x100000ULL) continue;
        memset(pathBuf, 0, sizeof(pathBuf));
        if (proc_regionfilename((pid_t)pid, region.start, pathBuf, sizeof(pathBuf) - 1) > 0) {
            if (strstr(pathBuf, "UnityFramework") != NULL) {
                if (ds_ff_is_unity_framework_header(vmMap, region.start)) {
                    return region.start;
                }
            }
        }
    }

    // Second pass: scan Mach-O MH_DYLIB headers by descending region size.
    // UnityFramework __TEXT is >64 MB, so checking large regions first finds it
    // in 1-2 page maps without thrashing the shared-page cache.
    static const uint64_t kMinSizes[] = {
        0x4000000ULL, // >= 64 MB
        0x1000000ULL, // >= 16 MB
        0x0100000ULL, // >= 1 MB
    };
    for (size_t pass = 0; pass < sizeof(kMinSizes) / sizeof(kMinSizes[0]); pass++) {
        uint64_t minSize = kMinSizes[pass];
        uint64_t maxSize = (pass == 0) ? UINT64_MAX : kMinSizes[pass - 1];
        for (const DSDebugVMRegion &region : regions) {
            uint64_t sz = region.end - region.start;
            if (sz < minSize || sz >= maxSize) continue;
            if (ds_ff_is_unity_framework_header(vmMap, region.start)) {
                return region.start;
            }
        }
    }
    return 0;
}

static bool ds_ff_ensure_attached(void) {
    if (!ds_is_ready()) return false;

    if (g_dsffPid && g_dsffVmMap && g_dsffUnityFrameworkBase) {
        if (!ds_pid_alive_userspace((pid_t)g_dsffPid)) {
            ds_ff_detach(false);
            return false;
        }
        if (ds_isvalid(g_dsffProc) && off_proc_p_pid) {
            uint32_t livePid = ds_kread32(g_dsffProc + off_proc_p_pid);
            if (livePid != g_dsffPid) {
                ds_ff_detach(false);
                return false;
            }
        }
        return true;
    }

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now < g_dsffNextAttach) return false;
    g_dsffNextAttach = now + 1.5;

    uint64_t proc = 0;
    for (size_t i = 0; i < sizeof(kDSFFTargetProcessNames) / sizeof(kDSFFTargetProcessNames[0]); i++) {
        proc = proc_find_by_name(kDSFFTargetProcessNames[i]);
        if (ds_isvalid(proc)) break;
    }
    if (!ds_isvalid(proc)) {
        ds_ff_set_status("No Free Fire process found");
        return false;
    }

    uint32_t pid = off_proc_p_pid ? ds_kread32(proc + off_proc_p_pid) : 0;
    if (!pid || !ds_pid_alive_userspace((pid_t)pid)) {
        ds_ff_set_status("FF pid invalid");
        return false;
    }

    uint64_t task = proc_task(proc);
    uint64_t vmMap = ds_isvalid(task) && off_task_map ? ds_kreadptr(task + off_task_map) : 0;
    if (!ds_isvalid(vmMap)) {
        ds_ff_set_status("PID:%u vmMap failed", pid);
        return false;
    }

    ds_debug_set_pre_unmap_hook(ds_ff_clear_live_before_unmap);
    if (!ds_debug_shmem_claim_target(DSDebugShmemOwner::FreeFire, (pid_t)pid, proc, vmMap)) {
        ds_ff_set_status("PID:%u shmem claim failed", pid);
        return false;
    }
    if (!ds_debug_vm_regions_rebuild(vmMap, (pid_t)pid, YES)) {
        ds_debug_shmem_release_owner(DSDebugShmemOwner::FreeFire, YES);
        ds_ff_set_status("PID:%u vm regions failed", pid);
        return false;
    }

    uint64_t ufBase = ds_ff_find_unity_framework_base(vmMap, pid);
    if (!ds_ff_valid(ufBase)) {
        ds_debug_shmem_release_owner(DSDebugShmemOwner::FreeFire, YES);
        ds_ff_set_status("PID:%u UnityFramework not found", pid);
        return false;
    }

    g_dsffProc = proc;
    g_dsffPid = pid;
    g_dsffVmMap = vmMap;
    g_dsffUnityFrameworkBase = ufBase;
    g_dsffRegionsReady = true;
    g_dsffCachedNativeCamera = 0;
    g_dsffCameraMatrixDetected = false;
    g_dsffCameraMatrixVerifiedWithLocal = false;
    g_dsffLastMatchPtr = 0;
    ds_ff_watch_target_pid(pid);
    ds_ff_set_status("PID:%u UF:0x%llx", pid, ufBase);
    return true;
}

#pragma mark - Unity Transform world position

static bool ds_ff_read_transform_pos(uint64_t managedTransform, DSFFVec3 *outPos) {
    if (!outPos || !ds_ff_valid(managedTransform)) return false;

    uint64_t nativeTransform = ds_ff_read_ptr(managedTransform + kDSFFUnityObjectCachedPtrOffset);
    if (!ds_ff_valid(nativeTransform)) return false;

    struct {
        uint64_t hierarchy;
        int32_t index;
        int32_t pad;
    } access = {};
    if (!ds_ff_read(nativeTransform + kDSFFNativeTransformAccessOffset, &access, sizeof(access))) {
        return false;
    }
    if (!ds_ff_valid(access.hierarchy) || access.index < 0 || access.index > 100000) {
        return false;
    }

    uint64_t localTransforms = ds_ff_read_ptr(
        access.hierarchy + kDSFFTransformHierarchyLocalTransformsOffset);
    uint64_t parentIndices = ds_ff_read_ptr(
        access.hierarchy + kDSFFTransformHierarchyParentIndicesOffset);
    if (!ds_ff_valid(localTransforms) || !ds_ff_valid(parentIndices)) {
        return false;
    }

    DSFFUnityTRS trs = {};
    if (!ds_ff_read(localTransforms + (uint64_t)access.index * sizeof(DSFFUnityTRS),
                    &trs, sizeof(trs))) {
        return false;
    }

    float rx = trs.pos.x;
    float ry = trs.pos.y;
    float rz = trs.pos.z;

    int32_t parentIdx = ds_ff_read_i32(
        parentIndices + (uint64_t)access.index * sizeof(int32_t), -1);
    int depth = 0;
    while (parentIdx >= 0 && parentIdx < 100000 && depth < 64) {
        DSFFUnityTRS p = {};
        if (!ds_ff_read(localTransforms + (uint64_t)parentIdx * sizeof(DSFFUnityTRS),
                        &p, sizeof(p))) {
            return false;
        }
        // Scale
        float sx = rx * p.scale.x;
        float sy = ry * p.scale.y;
        float sz = rz * p.scale.z;
        // Quaternion rotate: v' = v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v)
        float qx = p.rot.x, qy = p.rot.y, qz = p.rot.z, qw = p.rot.w;
        float tx = 2.0f * (qy * sz - qz * sy);
        float ty = 2.0f * (qz * sx - qx * sz);
        float tz = 2.0f * (qx * sy - qy * sx);
        rx = p.pos.x + sx + qw * tx + (qy * tz - qz * ty);
        ry = p.pos.y + sy + qw * ty + (qz * tx - qx * tz);
        rz = p.pos.z + sz + qw * tz + (qx * ty - qy * tx);

        parentIdx = ds_ff_read_i32(
            parentIndices + (uint64_t)parentIdx * sizeof(int32_t), -1);
        depth++;
    }

    if (!isfinite(rx) || !isfinite(ry) || !isfinite(rz)) return false;
    if (fabsf(rx) > 50000.0f || fabsf(ry) > 50000.0f || fabsf(rz) > 50000.0f) return false;
    outPos->x = rx;
    outPos->y = ry;
    outPos->z = rz;
    return true;
}

static bool ds_ff_read_transform_node_pos(uint64_t transformNode, DSFFVec3 *outPos) {
    if (!ds_ff_valid(transformNode)) return false;
    uint64_t managedTransform = ds_ff_read_ptr(
        transformNode + kDSFFTransformNodeTransformOffset);
    if (!ds_ff_valid(managedTransform)) return false;
    return ds_ff_read_transform_pos(managedTransform, outPos);
}

#pragma mark - Free Fire Camera ViewProjection

static void ds_ff_mul_mat4(const float a[16], const float b[16], float out[16]) {
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            out[col * 4 + row] =
                a[0 * 4 + row] * b[col * 4 + 0] +
                a[1 * 4 + row] * b[col * 4 + 1] +
                a[2 * 4 + row] * b[col * 4 + 2] +
                a[3 * 4 + row] * b[col * 4 + 3];
        }
    }
}

static void ds_ff_transpose_mat4(const float in[16], float out[16]) {
    for (int c = 0; c < 4; c++) {
        for (int r = 0; r < 4; r++) {
            out[c * 4 + r] = in[r * 4 + c];
        }
    }
}

static bool ds_ff_vp_matrix_structural_ok(const float m[16]) {
    for (int i = 0; i < 16; i++) {
        if (!isfinite(m[i]) || fabsf(m[i]) > 1e6f) return false;
    }
    // In a perspective ViewProjection (WorldToClip) column-major matrix,
    // the W-row (m[3], m[7], m[11]) is +/- the unit camera forward vector.
    float wLen = sqrtf(m[3] * m[3] + m[7] * m[7] + m[11] * m[11]);
    if (!isfinite(wLen) || wLen < 0.85f || wLen > 1.15f) return false;

    // Reject pure Projection matrices (which have zero translation in col 3: m[12], m[13], m[15] == 0).
    float transMag = fabsf(m[12]) + fabsf(m[13]) + fabsf(m[15]);
    if (transMag < 0.05f) return false;

    // X and Y rows must have non-trivial scale (focal length).
    float xLen = sqrtf(m[0] * m[0] + m[4] * m[4] + m[8] * m[8]);
    float yLen = sqrtf(m[1] * m[1] + m[5] * m[5] + m[9] * m[9]);
    if (xLen < 0.2f || xLen > 50.0f || yLen < 0.2f || yLen > 50.0f) return false;
    return true;
}

static bool ds_ff_project_world_to_screen(const float vp[16], const DSFFVec3 &world,
                                          float *outU, float *outV,
                                          float *outClipW = NULL) {
    // Unity column-major Matrix4x4: clip = VP * (x, y, z, 1)
    float clipX = vp[0] * world.x + vp[4] * world.y + vp[8]  * world.z + vp[12];
    float clipY = vp[1] * world.x + vp[5] * world.y + vp[9]  * world.z + vp[13];
    float clipW = vp[3] * world.x + vp[7] * world.y + vp[11] * world.z + vp[15];
    if (!isfinite(clipW) || clipW < 0.05f) return false;

    float ndcX = clipX / clipW;
    float ndcY = clipY / clipW;
    if (!isfinite(ndcX) || !isfinite(ndcY)) return false;

    if (outClipW) *outClipW = clipW;
    *outU = (ndcX + 1.0f) * 0.5f;
    *outV = (1.0f - ndcY) * 0.5f;
    return true;
}

static bool ds_ff_read_camera_vp(uint64_t nativeCamera,
                                 const DSFFVec3 *refLocalPos,
                                 float outVP[16]) {
    if (!ds_ff_valid(nativeCamera)) return false;

    // Reuse cached offset if valid (re-verify once localPos becomes available).
    if (g_dsffCameraMatrixDetected && g_dsffCachedNativeCamera == nativeCamera &&
        (g_dsffCameraMatrixVerifiedWithLocal || !refLocalPos)) {
        float raw[16] = {};
        bool readOk = false;
        if (g_dsffCameraMatrixIsPair) {
            float pair[32] = {};
            if (ds_ff_read(nativeCamera + g_dsffCameraMatrixOffset, pair, sizeof(pair))) {
                ds_ff_mul_mat4(pair + 16, pair, raw);
                readOk = true;
            }
        } else {
            readOk = ds_ff_read(nativeCamera + g_dsffCameraMatrixOffset, raw, sizeof(raw));
        }
        if (readOk) {
            if (g_dsffCameraMatrixTransposed) {
                ds_ff_transpose_mat4(raw, outVP);
            } else {
                memcpy(outVP, raw, sizeof(raw));
            }
            if (ds_ff_vp_matrix_structural_ok(outVP)) {
                return true;
            }
        }
        g_dsffCameraMatrixDetected = false;
        g_dsffCameraMatrixVerifiedWithLocal = false;
    }

    // Scan nativeCamera + 0x80 .. + 0x400 in a single read (896 bytes) to locate
    // the exact WorldToClip (ViewProjection) matrix across Unity 2020-2023 builds.
    static const uint64_t kScanBase = 0x80ULL;
    static const size_t kScanSize = 0x380;
    uint8_t buf[kScanSize] = {};
    if (!ds_ff_read(nativeCamera + kScanBase, buf, sizeof(buf))) {
        return false;
    }

    DSFFVec3 probePos = {};
    if (refLocalPos) {
        probePos = { refLocalPos->x, refLocalPos->y + 1.0f, refLocalPos->z };
    }

    bool found = false;
    float bestScore = 1e9f;
    uint64_t bestOffset = 0;
    bool bestTransposed = false;
    float bestVP[16] = {};

    for (size_t off = 0; off + 64 <= kScanSize; off += 4) {
        const float *candRaw = (const float *)(buf + off);
        for (int t = 0; t < 2; t++) {
            float m[16];
            if (t == 0) {
                memcpy(m, candRaw, sizeof(m));
            } else {
                ds_ff_transpose_mat4(candRaw, m);
            }
            if (!ds_ff_vp_matrix_structural_ok(m)) continue;

            if (refLocalPos) {
                float u = 0.0f, v = 0.0f, w = 0.0f;
                if (!ds_ff_project_world_to_screen(m, probePos, &u, &v, &w)) continue;
                if (w < 0.25f || w > 45.0f) continue;
                if (u < -0.10f || u > 1.10f || v < -0.10f || v > 1.10f) continue;
                float du = u - 0.5f;
                float dv = v - 0.55f;
                float score = du * du + dv * dv + (t ? 0.02f : 0.0f);
                if (!found || score < bestScore) {
                    found = true;
                    bestScore = score;
                    bestOffset = kScanBase + off;
                    bestTransposed = (t != 0);
                    memcpy(bestVP, m, sizeof(m));
                }
            } else if (!found && t == 0) {
                found = true;
                bestOffset = kScanBase + off;
                bestTransposed = false;
                memcpy(bestVP, m, sizeof(m));
            }
        }
    }

    if (found) {
        g_dsffCachedNativeCamera = nativeCamera;
        g_dsffCameraMatrixOffset = bestOffset;
        g_dsffCameraMatrixIsPair = false;
        g_dsffCameraMatrixTransposed = bestTransposed;
        g_dsffCameraMatrixVerifiedWithLocal = (refLocalPos != NULL);
        g_dsffCameraMatrixDetected = true;
        memcpy(outVP, bestVP, sizeof(bestVP));
        return true;
    }

    // Fallback: View + Projection pair at 0x80.
    float vp[16] = {};
    ds_ff_mul_mat4((const float *)(buf + 64), (const float *)buf, vp);
    if (ds_ff_vp_matrix_structural_ok(vp)) {
        g_dsffCachedNativeCamera = nativeCamera;
        g_dsffCameraMatrixOffset = kScanBase;
        g_dsffCameraMatrixIsPair = true;
        g_dsffCameraMatrixTransposed = false;
        g_dsffCameraMatrixVerifiedWithLocal = (refLocalPos != NULL);
        g_dsffCameraMatrixDetected = true;
        memcpy(outVP, vp, sizeof(vp));
        return true;
    }
    return false;
}

#pragma mark - Free Fire PRI DataPool & String readers

static bool ds_ff_read_pri_i32(uint64_t priDataPool, uint32_t varIndex, int32_t *outValue) {
    if (!ds_ff_valid(priDataPool) || !outValue) return false;
    uint64_t datasArray = ds_ff_read_ptr(priDataPool + kDSFFDataPoolDatasOffset);
    int32_t maxVarCount = ds_ff_read_i32(priDataPool + kDSFFDataPoolMaxVarCountOffset, 0);
    if (!ds_ff_valid(datasArray) || maxVarCount <= 0 || maxVarCount > 4096 ||
        (int32_t)varIndex >= maxVarCount) {
        return false;
    }

    uint64_t arrayLen = ds_ff_read_ptr(datasArray + kDSFFArrayLengthOffset);
    if (arrayLen <= varIndex || arrayLen > 4096) return false;

    uint64_t entryPtr = ds_ff_read_ptr(
        datasArray + kDSFFArrayDataOffset + (uint64_t)varIndex * sizeof(uint64_t));
    if (!ds_ff_valid(entryPtr)) return false;

    // Works for both PRIDataPool (inline union at +0x18) and PRIDataPoolUnsafe
    // (void* pointer to value at +0x18).
    uint64_t rawVal = ds_ff_read_ptr(entryPtr + kDSFFReplicationDataValueOffset);
    if (ds_ff_valid(rawVal)) {
        int32_t deref = 0;
        if (!ds_ff_read(rawVal, &deref, sizeof(deref))) return false;
        *outValue = deref;
        return true;
    }
    *outValue = (int32_t)(rawVal & 0xFFFFFFFFULL);
    return true;
}

static void ds_ff_read_il2cpp_string(uint64_t strPtr, char *outBuf, size_t outCap) {
    if (!outBuf || outCap == 0) return;
    outBuf[0] = '\0';
    if (!ds_ff_valid(strPtr)) return;

    int32_t length = ds_ff_read_i32(strPtr + kDSFFStringLengthOffset, 0);
    if (length <= 0 || length > 128) return;
    int32_t toRead = MIN(length, (int32_t)48);

    uint16_t utf16[48] = {};
    if (!ds_ff_read(strPtr + kDSFFStringFirstCharOffset, utf16, (size_t)toRead * sizeof(uint16_t))) {
        return;
    }

    size_t outIdx = 0;
    for (int32_t i = 0; i < toRead && outIdx + 1 < outCap; i++) {
        uint32_t cp = utf16[i];
        if (cp == 0) break;
        if (cp < 0x20) continue; // skip control chars
        if (cp >= 0xD800 && cp <= 0xDBFF && (i + 1) < toRead) {
            uint16_t lo = utf16[i + 1];
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                cp = 0x10000U + (((cp - 0xD800U) << 10) | (lo - 0xDC00U));
                i++;
            } else {
                continue;
            }
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
            continue;
        }

        if (cp < 0x80) {
            outBuf[outIdx++] = (char)cp;
        } else if (cp < 0x800 && outIdx + 2 < outCap) {
            outBuf[outIdx++] = (char)(0xC0 | (cp >> 6));
            outBuf[outIdx++] = (char)(0x80 | (cp & 0x3F));
        } else if (cp < 0x10000 && outIdx + 3 < outCap) {
            outBuf[outIdx++] = (char)(0xE0 | (cp >> 12));
            outBuf[outIdx++] = (char)(0x80 | ((cp >> 6) & 0x3F));
            outBuf[outIdx++] = (char)(0x80 | (cp & 0x3F));
        } else if (outIdx + 4 < outCap) {
            outBuf[outIdx++] = (char)(0xF0 | (cp >> 18));
            outBuf[outIdx++] = (char)(0x80 | ((cp >> 12) & 0x3F));
            outBuf[outIdx++] = (char)(0x80 | ((cp >> 6) & 0x3F));
            outBuf[outIdx++] = (char)(0x80 | (cp & 0x3F));
        } else {
            break;
        }
    }
    outBuf[outIdx] = '\0';
}

#pragma mark - Free Fire Player Collection

static int ds_ff_collect_players_from_byte_dict(uint64_t dictPtr, uint64_t outPlayers[kDSFFMaxPlayers]) {
    if (!ds_ff_valid(dictPtr)) return 0;
    uint64_t entriesArr = ds_ff_read_ptr(dictPtr + kDSFFDictEntriesOffset);
    int32_t count = ds_ff_read_i32(dictPtr + kDSFFDictCountOffset, 0);
    if (!ds_ff_valid(entriesArr) || count <= 0 || count > 256) return 0;

    uint64_t maxLen = ds_ff_read_ptr(entriesArr + kDSFFArrayLengthOffset);
    if (maxLen == 0 || maxLen > 512) return 0;
    int limit = (int)MIN((uint64_t)count, maxLen);

    // Dictionary.Entry<byte, Player>:
    // int32 hashCode (+0x00), int32 next (+0x04), uint8 key (+0x08), pad (+0x09..0x0F), Player* value (+0x10)
    struct {
        int32_t hashCode;
        int32_t next;
        uint64_t keyPadded;
        uint64_t value;
    } entry = {};

    int found = 0;
    for (int i = 0; i < limit && found < kDSFFMaxPlayers; i++) {
        if (!ds_ff_read(entriesArr + kDSFFArrayDataOffset + (uint64_t)i * sizeof(entry),
                        &entry, sizeof(entry))) {
            continue;
        }
        if (entry.hashCode < 0) continue;
        if (!ds_ff_valid(entry.value) || (entry.value & 0x7ULL)) continue;
        outPlayers[found++] = entry.value;
    }
    return found;
}

static int ds_ff_collect_players_from_id_dict(uint64_t dictPtr, uint64_t outPlayers[kDSFFMaxPlayers]) {
    if (!ds_ff_valid(dictPtr)) return 0;
    uint64_t entriesArr = ds_ff_read_ptr(dictPtr + kDSFFDictEntriesOffset);
    int32_t count = ds_ff_read_i32(dictPtr + kDSFFDictCountOffset, 0);
    if (!ds_ff_valid(entriesArr) || count <= 0 || count > 256) return 0;

    uint64_t maxLen = ds_ff_read_ptr(entriesArr + kDSFFArrayLengthOffset);
    if (maxLen == 0 || maxLen > 512) return 0;
    int limit = (int)MIN((uint64_t)count, maxLen);

    // Dictionary.Entry<HMGPJFPFGNN (24 bytes), Player>: stride = 40 bytes (0x28)
    struct {
        int32_t hashCode;
        int32_t next;
        uint8_t key[24];
        uint64_t value;
    } entry = {};

    int found = 0;
    for (int i = 0; i < limit && found < kDSFFMaxPlayers; i++) {
        if (!ds_ff_read(entriesArr + kDSFFArrayDataOffset + (uint64_t)i * sizeof(entry),
                        &entry, sizeof(entry))) {
            continue;
        }
        if (entry.hashCode < 0) continue;
        if (!ds_ff_valid(entry.value) || (entry.value & 0x7ULL)) continue;
        outPlayers[found++] = entry.value;
    }
    return found;
}

static int ds_ff_collect_players_from_list(uint64_t listPtr, uint64_t outPlayers[kDSFFMaxPlayers]) {
    if (!ds_ff_valid(listPtr)) return 0;
    uint64_t itemsArr = ds_ff_read_ptr(listPtr + kDSFFListItemsOffset);
    int32_t size = ds_ff_read_i32(listPtr + kDSFFListSizeOffset, 0);
    if (!ds_ff_valid(itemsArr) || size <= 0 || size > 256) return 0;

    uint64_t maxLen = ds_ff_read_ptr(itemsArr + kDSFFArrayLengthOffset);
    if (maxLen == 0 || maxLen > 512) return 0;
    int limit = (int)MIN((uint64_t)size, maxLen);

    int found = 0;
    for (int i = 0; i < limit && found < kDSFFMaxPlayers; i++) {
        uint64_t playerPtr = ds_ff_read_ptr(
            itemsArr + kDSFFArrayDataOffset + (uint64_t)i * sizeof(uint64_t));
        if (!ds_ff_valid(playerPtr) || (playerPtr & 0x7ULL)) continue;
        outPlayers[found++] = playerPtr;
    }
    return found;
}

// Collect all teammate Player* pointers from Match.KAEFOOJEJLP (Dictionary<byte, MatchTeam>)
static int ds_ff_collect_local_teammates(uint64_t match, uint64_t localPlayer,
                                         uint64_t outTeammates[32]) {
    if (!ds_ff_valid(match) || !ds_ff_valid(localPlayer)) return 0;
    uint64_t teamsDict = ds_ff_read_ptr(match + kDSFFMatchTeamsByByteDictOffset);
    if (!ds_ff_valid(teamsDict)) return 0;

    uint64_t teamPtrs[kDSFFMaxPlayers] = {};
    int teamCount = ds_ff_collect_players_from_byte_dict(teamsDict, teamPtrs);
    if (teamCount <= 0) return 0;

    static const uint64_t kTeamDictOffsets[] = {
        kDSFFMatchTeamPlayersDict1Offset,
        kDSFFMatchTeamPlayersDict2Offset,
        kDSFFMatchTeamPlayersDict3Offset,
    };

    for (int t = 0; t < teamCount; t++) {
        uint64_t team = teamPtrs[t];
        if (!ds_ff_valid(team)) continue;

        uint64_t members[32] = {};
        int memberCount = 0;
        bool containsLocal = false;

        for (size_t d = 0; d < sizeof(kTeamDictOffsets) / sizeof(kTeamDictOffsets[0]); d++) {
            uint64_t dictPtr = ds_ff_read_ptr(team + kTeamDictOffsets[d]);
            if (!ds_ff_valid(dictPtr)) continue;
            uint64_t tmp[kDSFFMaxPlayers] = {};
            int n = ds_ff_collect_players_from_id_dict(dictPtr, tmp);
            for (int j = 0; j < n; j++) {
                uint64_t p = tmp[j];
                if (p == localPlayer) containsLocal = true;
                bool dup = false;
                for (int k = 0; k < memberCount; k++) {
                    if (members[k] == p) { dup = true; break; }
                }
                if (!dup && memberCount < 32) {
                    members[memberCount++] = p;
                }
            }
        }

        if (containsLocal) {
            memcpy(outTeammates, members, sizeof(uint64_t) * (size_t)memberCount);
            return memberCount;
        }
    }
    return 0;
}

static bool ds_ff_is_in_ptr_list(uint64_t ptr, const uint64_t *list, int count) {
    for (int i = 0; i < count; i++) {
        if (list[i] == ptr) return true;
    }
    return false;
}

// Map Free Fire bone_* name (from DUMPFF/stringliteral.json) to DSFFBoneIdx (0..15)
static int ds_ff_bone_index_from_name(const char *name) {
    if (!name || name[0] == '\0') return -1;
    if (strcmp(name, "bone_Head") == 0) return 0;
    if (strcmp(name, "bone_Neck") == 0) return 1;
    if (strcmp(name, "bone_Spine1") == 0 || strcmp(name, "bone_Spine01") == 0 ||
        strcmp(name, "bone_Spine") == 0) return 2;
    if (strcmp(name, "bone_Hips") == 0 || strcmp(name, "bone_Pelvis") == 0) return 3;
    if (strcmp(name, "bone_LeftArm") == 0 || strcmp(name, "bone_LeftClav") == 0) return 4;
    if (strcmp(name, "bone_LeftForeArm") == 0) return 5;
    if (strcmp(name, "bone_LeftHand") == 0) return 6;
    if (strcmp(name, "bone_RightArm") == 0 || strcmp(name, "bone_RightClav") == 0) return 7;
    if (strcmp(name, "bone_RightForeArm") == 0) return 8;
    if (strcmp(name, "bone_RightHand") == 0) return 9;
    if (strcmp(name, "bone_LeftLegUpper") == 0) return 10;
    if (strcmp(name, "bone_LeftLeg") == 0) return 11;
    if (strcmp(name, "bone_LeftAnkle") == 0 || strcmp(name, "bone_LeftToe") == 0) return 12;
    if (strcmp(name, "bone_RightLegUpper") == 0) return 13;
    if (strcmp(name, "bone_RightLeg") == 0) return 14;
    if (strcmp(name, "bone_RightAnkle") == 0 || strcmp(name, "bone_RightToe") == 0) return 15;
    return -1;
}

// Read skeleton bone positions from Entity.m_cachedTransformNodeDic (player + 0x48)
static void ds_ff_read_player_skeleton(uint64_t player,
                                       const float vp[16],
                                       bool hasHead, const DSFFVec3 &headWorld,
                                       bool hasHip, const DSFFVec3 &hipWorld,
                                       DSFFProjectedPlayer &dst) {
    dst.boneValidMask = 0;

    uint64_t boneNodes[kDSFFBoneCount] = {};
    uint64_t dicPtr = ds_ff_read_ptr(player + kDSFFEntityCachedTransformNodeDicOffset);
    if (ds_ff_valid(dicPtr)) {
        uint64_t entriesArr = ds_ff_read_ptr(dicPtr + kDSFFDictEntriesOffset);
        int32_t count = ds_ff_read_i32(dicPtr + kDSFFDictCountOffset, 0);
        if (ds_ff_valid(entriesArr) && count > 0 && count <= 128) {
            uint64_t maxLen = ds_ff_read_ptr(entriesArr + kDSFFArrayLengthOffset);
            if (maxLen > 0 && maxLen <= 256) {
                int limit = (int)MIN((uint64_t)count, maxLen);
                struct {
                    int32_t hashCode;
                    int32_t next;
                    uint64_t keyStr;
                    uint64_t nodeVal;
                } entry = {};
                for (int i = 0; i < limit; i++) {
                    if (!ds_ff_read(entriesArr + kDSFFArrayDataOffset + (uint64_t)i * sizeof(entry),
                                    &entry, sizeof(entry))) {
                        continue;
                    }
                    if (entry.hashCode < 0) continue;
                    if (!ds_ff_valid(entry.keyStr) || !ds_ff_valid(entry.nodeVal)) continue;
                    char boneName[48] = {};
                    ds_ff_read_il2cpp_string(entry.keyStr, boneName, sizeof(boneName));
                    int bIdx = ds_ff_bone_index_from_name(boneName);
                    if (bIdx >= 0 && bIdx < kDSFFBoneCount && boneNodes[bIdx] == 0) {
                        boneNodes[bIdx] = entry.nodeVal;
                    }
                }
            }
        }
    }

    for (int b = 0; b < kDSFFBoneCount; b++) {
        DSFFVec3 pos = {};
        bool ok = false;
        if (boneNodes[b]) {
            ok = ds_ff_read_transform_node_pos(boneNodes[b], &pos);
        } else if (b == 0 && hasHead) {
            pos = headWorld;
            ok = true;
        } else if (b == 3 && hasHip) {
            pos = hipWorld;
            ok = true;
        }
        if (!ok) continue;

        float u = 0.0f, v = 0.0f;
        if (!ds_ff_project_world_to_screen(vp, pos, &u, &v)) continue;
        if (u < -0.35f || u > 1.35f || v < -0.35f || v > 1.35f) continue;
        dst.boneU[b] = u;
        dst.boneV[b] = v;
        dst.boneValidMask |= (uint16_t)(1u << b);
    }
}

#pragma mark - Free Fire Main Tick

static void ds_ff_tick(void) {
    if (!ds_ff_esp_enabled()) {
        if (g_dsffHasSource.load(std::memory_order_acquire)) {
            ds_ff_clear_published();
        }
        return;
    }

    if (!ds_ff_ensure_attached()) {
        if (g_dsffHasSource.load(std::memory_order_acquire)) {
            ds_ff_clear_published();
        }
        return;
    }

    // 1. GameFacade_TypeInfo -> static_fields -> CurrentMatchGame
    uint64_t gameFacadeClass = ds_ff_read_ptr(
        g_dsffUnityFrameworkBase + kDSFFGameFacadeTypeInfoRva);
    if (!ds_ff_valid(gameFacadeClass)) {
        ds_ff_set_status("PID:%u GameFacade null", g_dsffPid);
        ds_ff_clear_published();
        return;
    }
    uint64_t staticFields = ds_ff_read_ptr(gameFacadeClass + kDSFFIl2CppStaticFieldsOffset);
    if (!ds_ff_valid(staticFields)) {
        ds_ff_set_status("PID:%u staticFields null", g_dsffPid);
        ds_ff_clear_published();
        return;
    }
    uint64_t matchGame = ds_ff_read_ptr(staticFields + kDSFFGameFacadeCurrentMatchGameOffset);
    if (!ds_ff_valid(matchGame)) {
        ds_ff_set_status("PID:%u Lobby (no match)", g_dsffPid);
        ds_ff_clear_published();
        return;
    }

    // 2. MatchGame -> m_Match & m_CameraControllerManager
    uint64_t match = ds_ff_read_ptr(matchGame + kDSFFMatchGameMatchOffset);
    uint64_t camMgr = ds_ff_read_ptr(matchGame + kDSFFMatchGameCameraMgrOffset);
    if (!ds_ff_valid(match) || !ds_ff_valid(camMgr)) {
        ds_ff_set_status("PID:%u M:%d C:%d", g_dsffPid,
                         ds_ff_valid(match) ? 1 : 0, ds_ff_valid(camMgr) ? 1 : 0);
        ds_ff_clear_published();
        return;
    }

    if (match != g_dsffLastMatchPtr) {
        g_dsffLastMatchPtr = match;
        g_dsffMatchEpoch++;
        g_dsffCameraMatrixDetected = false;
        g_dsffCameraMatrixVerifiedWithLocal = false;
    }

    // 3. LocalPlayer, LocalTeam mates, LocalFactionId, and LocalPosition
    uint64_t localPlayer = ds_ff_read_ptr(match + kDSFFMatchLocalPlayerOffset);
    int32_t localFactionId = -1;
    DSFFVec3 localPos = {};
    bool hasLocalPos = false;
    uint64_t teammatePtrs[32] = {};
    int teammateCount = ds_ff_collect_local_teammates(match, localPlayer, teammatePtrs);
    if (ds_ff_valid(localPlayer)) {
        uint64_t localPri = ds_ff_read_ptr(localPlayer + kDSFFEntityPRIDataPoolOffset);
        if (ds_ff_valid(localPri)) {
            int32_t fVal = -1;
            if (ds_ff_read_pri_i32(localPri, kDSFFPriFactionIdIndex, &fVal) && fVal > 0) {
                localFactionId = fVal;
            }
        }
        uint64_t localTransform = ds_ff_read_ptr(
            localPlayer + kDSFFEntityCachedTransformOffset);
        hasLocalPos = ds_ff_read_transform_pos(localTransform, &localPos);
        if (!hasLocalPos) {
            uint64_t localHip = ds_ff_read_ptr(localPlayer + kDSFFPlayerHipNodeOffset);
            if (ds_ff_read_transform_node_pos(localHip, &localPos)) {
                localPos.y -= 0.95f;
                hasLocalPos = true;
            }
        }
    }

    // 4. CameraControllerManager -> MainCamera -> nativeCamera -> ViewProjection
    uint64_t managedCamera = ds_ff_read_ptr(camMgr + kDSFFCameraMgrMainCameraOffset);
    if (!ds_ff_valid(managedCamera)) {
        managedCamera = ds_ff_read_ptr(camMgr + kDSFFCameraMgrFallbackCameraOffset);
    }
    uint64_t nativeCamera = ds_ff_valid(managedCamera)
        ? ds_ff_read_ptr(managedCamera + kDSFFUnityObjectCachedPtrOffset) : 0;
    float vp[16] = {};
    if (!ds_ff_read_camera_vp(nativeCamera, hasLocalPos ? &localPos : NULL, vp)) {
        ds_ff_set_status("PID:%u No VP (cam:%d lp:%d)", g_dsffPid,
                         ds_ff_valid(nativeCamera) ? 1 : 0, hasLocalPos ? 1 : 0);
        ds_ff_clear_published();
        return;
    }

    // 5. Collect players (try MIFJEJHFJHE byte dict, then DEPGPMJOCKH ID dict, then HLHCOMMNLML list)
    uint64_t rawPlayers[kDSFFMaxPlayers] = {};
    int rawCount = ds_ff_collect_players_from_byte_dict(
        ds_ff_read_ptr(match + kDSFFMatchPlayersByByteDictOffset), rawPlayers);
    if (rawCount <= 0) {
        rawCount = ds_ff_collect_players_from_id_dict(
            ds_ff_read_ptr(match + kDSFFMatchPlayersByIdDictOffset), rawPlayers);
    }
    if (rawCount <= 0) {
        rawCount = ds_ff_collect_players_from_list(
            ds_ff_read_ptr(match + kDSFFMatchPlayerListOffset), rawPlayers);
    }

    bool showBots = ds_ff_esp_show_bots_enabled();
    bool wantSkeleton = ds_ff_esp_skeleton_enabled();
    DSFFProjectedPlayer next[kDSFFMaxPlayers] = {};
    int nextCount = 0;

    for (int i = 0; i < rawCount && nextCount < kDSFFMaxPlayers; i++) {
        uint64_t player = rawPlayers[i];
        if (!ds_ff_valid(player) || player == localPlayer) continue;

        // Skip recycled entities
        if (ds_ff_read_u8(player + kDSFFEntityRecycleOffset, 0) != 0) continue;

        // Skip teammates via MatchTeam membership (BR Squad/Duo, CS, Custom, etc.)
        if (teammateCount > 0 && ds_ff_is_in_ptr_list(player, teammatePtrs, teammateCount)) {
            continue;
        }

        // Bot filter
        bool isBot = ds_ff_read_u8(player + kDSFFPlayerIsClientBotOffset, 0) != 0;
        if (isBot && !showBots) continue;

        // Read HP / MaxHP / KnockDown / FactionId from PRIDataPool
        uint64_t priPool = ds_ff_read_ptr(player + kDSFFEntityPRIDataPoolOffset);
        int32_t hp = 200;
        int32_t maxHp = 200;
        bool hpValid = false;
        bool knocked = false;
        if (ds_ff_valid(priPool)) {
            if (localFactionId > 0) {
                int32_t pFaction = -1;
                if (ds_ff_read_pri_i32(priPool, kDSFFPriFactionIdIndex, &pFaction) &&
                    pFaction == localFactionId) {
                    continue;
                }
            }
            int32_t curHpVal = 0;
            if (ds_ff_read_pri_i32(priPool, kDSFFPriCurHpIndex, &curHpVal)) {
                hp = curHpVal;
                hpValid = true;
            }
            int32_t maxHpVal = 0;
            if (ds_ff_read_pri_i32(priPool, kDSFFPriMaxHpIndex, &maxHpVal) && maxHpVal > 0) {
                maxHp = maxHpVal;
            }
            int32_t knockVal = 0;
            if (ds_ff_read_pri_i32(priPool, kDSFFPriIsKnockDownIndex, &knockVal)) {
                knocked = (knockVal != 0);
            }
        }
        if (hpValid && hp <= 0) continue;
        if (maxHp < hp) maxHp = hp > 0 ? hp : 200;

        // World positions: root (feet), hip, and head
        uint64_t rootTransform = ds_ff_read_ptr(player + kDSFFEntityCachedTransformOffset);
        DSFFVec3 rootPos = {};
        bool hasRootPos = ds_ff_read_transform_pos(rootTransform, &rootPos);
        uint64_t headNode = ds_ff_read_ptr(player + kDSFFPlayerHeadNodeOffset);
        DSFFVec3 exactHead = {};
        bool hasHeadPos = ds_ff_read_transform_node_pos(headNode, &exactHead);
        uint64_t hipNode = ds_ff_read_ptr(player + kDSFFPlayerHipNodeOffset);
        DSFFVec3 exactHip = {};
        bool hasHipPos = ds_ff_read_transform_node_pos(hipNode, &exactHip);
        if (!hasRootPos) {
            if (hasHipPos) {
                rootPos = { exactHip.x, exactHip.y - 0.95f, exactHip.z };
                hasRootPos = true;
            } else if (hasHeadPos) {
                rootPos = { exactHead.x, exactHead.y - 1.65f, exactHead.z };
                hasRootPos = true;
            }
        }
        if (!hasRootPos) continue;

        DSFFVec3 headPos = { rootPos.x, rootPos.y + 1.65f, rootPos.z };
        if (hasHeadPos) {
            float dy = exactHead.y - rootPos.y;
            if (dy > 0.25f && dy < 3.0f) {
                headPos = exactHead;
                headPos.y += 0.22f; // top of head margin
            }
        }

        // Project head & feet to normalized screen coordinates
        float headU = 0.0f, headV = 0.0f;
        float footU = 0.0f, footV = 0.0f;
        if (!ds_ff_project_world_to_screen(vp, headPos, &headU, &headV)) continue;
        if (!ds_ff_project_world_to_screen(vp, rootPos, &footU, &footV)) continue;

        // Discard wildly off-screen projections
        if (headU < -0.25f || headU > 1.25f || headV < -0.25f || headV > 1.25f) continue;

        float dist = 0.0f;
        if (hasLocalPos) {
            float dx = rootPos.x - localPos.x;
            float dy = rootPos.y - localPos.y;
            float dz = rootPos.z - localPos.z;
            dist = sqrtf(dx * dx + dy * dy + dz * dz);
        }

        DSFFProjectedPlayer &dst = next[nextCount++];
        dst.playerPtr = player;
        dst.headU = headU;
        dst.headV = headV;
        dst.footU = footU;
        dst.footV = footV;
        dst.distance = dist;
        dst.hp = hp;
        dst.maxHp = maxHp;
        dst.hpValid = hpValid;
        dst.knocked = knocked;
        dst.isBot = isBot;
        dst.visible = true;
        dst.boneValidMask = 0;

        if (wantSkeleton) {
            ds_ff_read_player_skeleton(player, vp, hasHeadPos, exactHead, hasHipPos, exactHip, dst);
        }

        uint64_t namePtr = ds_ff_read_ptr(player + kDSFFPlayerNickNameOffset);
        if (!ds_ff_valid(namePtr)) {
            namePtr = ds_ff_read_ptr(player + kDSFFPlayerOriginalNickNameOffset);
        }
        ds_ff_read_il2cpp_string(namePtr, dst.name, sizeof(dst.name));
        if (dst.name[0] == '\0') {
            snprintf(dst.name, sizeof(dst.name), isBot ? "BOT" : "Enemy");
        }
    }

    ds_ff_set_status("PID:%u CAM:0x%llx%s Raw:%d Vis:%d",
                     g_dsffPid, g_dsffCameraMatrixOffset,
                     g_dsffCameraMatrixTransposed ? "T" : "",
                     rawCount, nextCount);

    os_unfair_lock_lock(&g_dsffSnapshotLock);
    g_dsffProjectedPlayerCount = nextCount;
    if (nextCount > 0) {
        memcpy(g_dsffProjectedPlayers, next, sizeof(DSFFProjectedPlayer) * (size_t)nextCount);
    }
    g_dsffPublishedEpoch = g_dsffMatchEpoch;
    os_unfair_lock_unlock(&g_dsffSnapshotLock);
    g_dsffHasSource.store(nextCount > 0, std::memory_order_release);
}
