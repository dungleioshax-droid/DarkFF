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

// DUMPFF/script.json TypeInfo RVAs
static const uint64_t kDSFFGameFacadeTypeInfoRva = 0x0BA0F5A8ULL;           // COW.GameFacade_TypeInfo
static const uint64_t kDSFFTrainingOnlineTypeInfoRva = 0x0BA0D788ULL;       // COW.GamePlay.EIJPMNHLIFK_TypeInfo
static const uint64_t kDSFFTrainingOfflineTypeInfoRva = 0x0BA07EB8ULL;      // COW.GamePlay.BCNDIAAEEGK_TypeInfo
static const uint64_t kDSFFTrainingDummyTypeInfoRva = 0x0BA165D0ULL;        // COW.GamePlay.Player_TrainingHumanTarget_TypeInfo
static const uint64_t kDSFFTrainingStandDummyTypeInfoRva = 0x0BA165D8ULL;   // COW.GamePlay.Player_TrainingHumanTarget_Stand_TypeInfo
static const uint64_t kDSFFNetworkAIPawnTypeInfoRva = 0x0BA14CA0ULL;        // COW.GamePlay.NetworkAIPawn_TypeInfo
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
static const uint64_t kDSFFMatchPlayersExtraDictOffset = 0x150ULL; // OKGJOOPKCKB
static const uint64_t kDSFFMatchPlayerListOffset = 0x158ULL;       // HLHCOMMNLML
static const uint64_t kDSFFMatchPlayerList2Offset = 0x160ULL;      // ALHEBBHGDNM
static const uint64_t kDSFFMatchAIPawnsDictOffset = 0x168ULL;      // CNDCNGBEJBA: Dictionary<HMGPJFPFGNN, NetworkAIPawn>
static const uint64_t kDSFFMatchTeamsByByteDictOffset = 0x180ULL; // KAEFOOJEJLP: Dictionary<byte, MatchTeam>
// COW.GamePlay.NetworkAIPawn instance fields
static const uint64_t kDSFFAIPawnNickNameOffset = 0xD8ULL;         // ELAEOPJOCGD
static const uint64_t kDSFFAIPawnHeadNodeOffset = 0xE8ULL;         // BOABJPBOPBA
static const uint64_t kDSFFAIPawnHipNodeOffset = 0xF0ULL;          // GPGBNJFKDKB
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
static const uint64_t kDSFFPlayerMainCamTransformOffset = 0x460ULL;      // COW.GamePlay.Player.MainCameraTransform
static const uint64_t kDSFFPlayerIdTeamIdSubOffset = 0x04ULL;
static const uint64_t kDSFFPlayerNickNameOffset = 0x508ULL;
static const uint64_t kDSFFPlayerOriginalNickNameOffset = 0x510ULL;
static const uint64_t kDSFFPlayerIsClientBotOffset = 0x518ULL;
static const uint64_t kDSFFPlayerAimRotPrimaryOffset = 0x5C8ULL;         // COW.GamePlay.Player.KPJBJIPPDEA (right after AimCount)
static const uint64_t kDSFFPlayerActiveWeaponOffset = 0x678ULL;    // ActiveUISightingWeapon (LLKBKJNHFAO)
static const uint64_t kDSFFPlayerNextFireAuxOffset = 0x688ULL;           // COW.GamePlay.Player.NextFireActionFromAuxButton (bool)
static const uint64_t kDSFFPlayerAimRotBackingOffset = 0x68CULL;         // COW.GamePlay.Player.<FABFBCAOJLP>k__BackingField
static const uint64_t kDSFFPlayerAuxAimRotOffset = 0x6A8ULL;             // COW.GamePlay.Player.<OKOONBOMFOO>k__BackingField (AuxAimRotation)
static const uint64_t kDSFFPlayerFallbackWeaponOffset = 0x1970ULL; // CEMHJOIHAHH (LLKBKJNHFAO)
static const uint64_t kDSFFPlayerLastFireBtnDownTimeOffset = 0x19ECULL;  // COW.GamePlay.Player.LastFireBtnDownTime
static const uint64_t kDSFFPlayerCurrentAimRotOffset = 0x1C94ULL;        // COW.GamePlay.Player.m_CurrentAimRotation
static const uint64_t kDSFFWeaponItemIdOffset = 0x10ULL;           // DJKGFKKGLKK.HJPOPLNIOEA
static const uint64_t kDSFFWeaponNameStrOffset = 0x18ULL;          // DJKGFKKGLKK.JANJDCFJMDH
static const uint64_t kDSFFPlayerHeadNodeOffset = 0x718ULL;
static const uint64_t kDSFFPlayerHipNodeOffset = 0x720ULL;
static const uint64_t kDSFFPlayerHeadColliderOffset = 0x7B8ULL;          // COW.GamePlay.Player.ECGMGLKPHAG (HeadCollider)
static const uint64_t kDSFFPlayerWorkData1Offset = 0x8A0ULL;             // COW.GamePlay.Player.BDINPCKJMML (BFLJELIKOKO -> sAim1)
static const uint64_t kDSFFPlayerWorkData2Offset = 0x8B0ULL;             // COW.GamePlay.Player.LNOLMFBBDED (NAEPGDMBJPC)
static const uint64_t kDSFFWorkData1FireCmdOffset = 0x28ULL;             // BFLJELIKOKO.GNDGHNNDDIN (JDGEPLPBDMC -> sAim2)
static const uint64_t kDSFFWorkData2FireCmdOffset = 0x20ULL;             // NAEPGDMBJPC.HLMELJHPDDI (JDGEPLPBDMC)
// COW.GamePlay.JDGEPLPBDMC (Fire action command, DUMPFF/dump.cs TypeDefIndex 36964)
static const uint64_t kDSFFFireCmdStateOffset = 0x10ULL;                 // OEBEEPDIKDK (0=NONE, 1=FIRING, 2=CANCEL)
static const uint64_t kDSFFFireCmdVec20Offset = 0x20ULL;                 // Vector3 HGIAMANHDKA
static const uint64_t kDSFFFireCmdVec2COffset = 0x2CULL;                 // Vector3 PKCPHAEJBCJ (sAim4)
static const uint64_t kDSFFFireCmdVec38Offset = 0x38ULL;                 // Vector3 ABONEPPBFHO (sAim3)
static const uint64_t kDSFFPlayerVisibleMaskObjOffset = 0xB68ULL;        // BitArrayBoolean BCPEOONICPE
static const uint64_t kDSFFPlayerLastAimInfoOffset = 0xF18ULL;           // COW.GamePlay.Player.AHIECPJOJOL (JNHPMNJDKEN)
static const uint64_t kDSFFPlayerLastAuxAimInfoOffset = 0xF20ULL;        // COW.GamePlay.Player.BDIDJEBPDHD (JNHPMNJDKEN)
static const uint64_t kDSFFPlayerLastAimAdjustedOffset = 0xF28ULL;       // COW.GamePlay.Player.LastAimingInfoFromWeaponAdjusted
static const uint64_t kDSFFPlayerLastAimTargetOffset = 0xF30ULL;         // COW.GamePlay.Player.<CIAJAPHKPFN>k__BackingField (FDAJGPHKDCE)
// COW.GamePlay.AttackableEntity & NetworkAIPawn colliders (DUMPFF/dump.cs)
static const uint64_t kDSFFAttackableLockedColliderOffset = 0x80ULL;     // AttackableEntity.<FNIIINLKLND>k__BackingField
static const uint64_t kDSFFAIPawnBoxColliderOffset = 0x100ULL;           // NetworkAIPawn.HBBBKAGDLHE
static const uint64_t kDSFFAIPawnCapsuleColliderOffset = 0x110ULL;       // NetworkAIPawn.NDICJKDEIND
// COW.GamePlay.JNHPMNJDKEN (HitObjectInfo, DUMPFF/dump.cs TypeDefIndex 36647)
static const uint64_t kDSFFHitInfoColliderOffset = 0x20ULL;              // FDLEJHEJIOO (Collider)
static const uint64_t kDSFFHitInfoPointOffset = 0x28ULL;                 // IOOEGEGOKKM (Vector3 HitPoint)
static const uint64_t kDSFFHitInfoNormalOffset = 0x34ULL;                // FNGPECCEDNC (Vector3 HitNormal)
static const uint64_t kDSFFHitInfoStartPosOffset = 0x40ULL;              // DMHAABEHJFF (Vector3 StartPos)
static const uint64_t kDSFFHitInfoRayDirOrEndOffset = 0x4CULL;           // DBLKHBPJNBJ (Vector3 RayDir / EndPos)
static const uint64_t kDSFFHitInfoDistanceOffset = 0x5CULL;              // IKPHKDEOIGF (float Distance)
static const uint64_t kDSFFHitInfoBodyPartOffset = 0x64ULL;              // IPHCIFLEPML (EPKKBKAKNIP: Head = 1, Body = 2)
static const int32_t  kDSFFHitBodyPartHead = 1;
// EIJPMNHLIFK (Online Training MatchGame) & BCNDIAAEEGK (Offline Training MatchGame)
static const uint64_t kDSFFTrainingOnlineQueue1Offset = 0x4C8ULL; // Queue<Player_TrainingHumanTarget>
static const uint64_t kDSFFTrainingOnlineQueue2Offset = 0x4D0ULL; // Queue<Player_TrainingHumanTarget>
static const uint64_t kDSFFTrainingOnlineStandListOffset = 0x4D8ULL; // List<Player_TrainingHumanTarget_Stand>
static const uint64_t kDSFFTrainingOfflineQueue1Offset = 0x2A0ULL;
static const uint64_t kDSFFTrainingOfflineQueue2Offset = 0x2A8ULL;
static const uint64_t kDSFFTrainingOfflineStandListOffset = 0x2B0ULL;
// GCommon.ReplicationDataPool / ReplicationDataPoolUnsafe
static const uint64_t kDSFFDataPoolDatasOffset = 0x10ULL;
static const uint64_t kDSFFDataPoolMaxVarCountOffset = 0x18ULL;
static const uint64_t kDSFFReplicationDataValueOffset = 0x18ULL;
// ELEDMAJOCEG (Player PRI indices)
static const uint32_t kDSFFPriCurHpIndex = 0;
static const uint32_t kDSFFPriMaxHpIndex = 1;
static const uint32_t kDSFFPriItemOnHandIndex = 4;
static const uint32_t kDSFFPriStatusIndex = 11;
static const uint32_t kDSFFPriFiringStatusIndex = 21;                    // ELEDMAJOCEG.EPRI_PLAYER_FIRING_STATUS
static const uint32_t kDSFFPriFactionIdIndex = 34;
static const uint32_t kDSFFPriTrainingZoneIndex = 37;
static const uint32_t kDSFFPriHideIndex = 40;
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
static int g_dsffCameraMissCount = 0;
static uint64_t g_dsffMatchEpoch = 1;
static uint64_t g_dsffLastMatchPtr = 0;
static float g_dsffLastFireBtnDownTime = -1.0f;
static CFAbsoluteTime g_dsffFirePulseUntil = 0.0;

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
static int g_dsffTotalEnemyCount = 0;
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
static std::atomic<bool> g_dsffEspWeapon(true);
static std::atomic<bool> g_dsffAimbot(false);
static std::atomic<bool> g_dsffSilentAim(false);
static std::atomic<bool> g_dsffSilentShowFov(true);
static std::atomic<float> g_dsffSilentFov(120.0f);
static std::atomic<float> g_dsffViewportW(844.0f);
static std::atomic<float> g_dsffViewportH(390.0f);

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
static bool ds_ff_esp_weapon_enabled(void) {
    return g_dsffEspWeapon.load(std::memory_order_acquire);
}
static bool ds_ff_aimbot_enabled(void) {
    return g_dsffAimbot.load(std::memory_order_acquire);
}
static bool ds_ff_silent_aim_enabled(void) {
    return g_dsffSilentAim.load(std::memory_order_acquire);
}
static bool ds_ff_silent_show_fov_enabled(void) {
    return g_dsffSilentShowFov.load(std::memory_order_acquire);
}
static float ds_ff_silent_fov(void) {
    return g_dsffSilentFov.load(std::memory_order_acquire);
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
static void ds_ff_esp_set_weapon(bool v) {
    g_dsffEspWeapon.store(v, std::memory_order_release);
}
static void ds_ff_aimbot_set_enabled(bool v) {
    g_dsffAimbot.store(v, std::memory_order_release);
}
static void ds_ff_silent_aim_set_enabled(bool v) {
    g_dsffSilentAim.store(v, std::memory_order_release);
}
static void ds_ff_silent_show_fov_set_enabled(bool v) {
    g_dsffSilentShowFov.store(v, std::memory_order_release);
}
static void ds_ff_silent_set_fov(float radiusPt) {
    if (!isfinite(radiusPt)) return;
    if (radiusPt < 40.0f) radiusPt = 40.0f;
    if (radiusPt > 280.0f) radiusPt = 280.0f;
    g_dsffSilentFov.store(radiusPt, std::memory_order_release);
}
static void ds_ff_set_viewport_size(float width, float height) {
    if (!isfinite(width) || !isfinite(height) || width < 100.0f || height < 100.0f) return;
    g_dsffViewportW.store(width, std::memory_order_release);
    g_dsffViewportH.store(height, std::memory_order_release);
}

static inline bool ds_ff_valid(uint64_t address) {
    return ds_debug_user_address(address);
}

static bool ds_ff_read(uint64_t address, void *buffer, size_t size) {
    if (!g_dsffVmMap || !ds_ff_valid(address) || !buffer || size == 0) return false;
    return ds_debug_read_bytes(g_dsffVmMap, address, buffer, size) ? true : false;
}

static bool ds_ff_write(uint64_t address, const void *buffer, size_t size) {
    if (!g_dsffVmMap || !ds_ff_valid(address) || !buffer || size == 0) return false;
    return ds_debug_write_bytes(g_dsffVmMap, address, buffer, size) ? true : false;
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
    g_dsffTotalEnemyCount = 0;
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
    g_dsffLastFireBtnDownTime = -1.0f;
    g_dsffFirePulseUntil = 0.0;
    ds_ff_set_status("Waiting for Free Fire...");
}

static void ds_ff_overlay_reset(void) {
    ds_ff_clear_published();
}

static bool ds_ff_has_render_source(void) {
    return g_dsffHasSource.load(std::memory_order_acquire);
}

static int ds_ff_copy_projected_players(DSFFProjectedPlayer out[kDSFFMaxPlayers],
                                        uint64_t *epochOut,
                                        int *totalEnemyCountOut) {
    if (!out) return -1;
    os_unfair_lock_lock(&g_dsffSnapshotLock);
    int count = MIN(MAX(g_dsffProjectedPlayerCount, 0), kDSFFMaxPlayers);
    if (count > 0) {
        memcpy(out, g_dsffProjectedPlayers, sizeof(DSFFProjectedPlayer) * (size_t)count);
    }
    if (epochOut) *epochOut = g_dsffPublishedEpoch;
    if (totalEnemyCountOut) *totalEnemyCountOut = g_dsffTotalEnemyCount;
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

static bool ds_ff_read_hierarchy_pos(uint64_t localTransforms,
                                     uint64_t parentIndices,
                                     int32_t tfIndex,
                                     DSFFVec3 *outPos) {
    if (!outPos || !ds_ff_valid(localTransforms) || !ds_ff_valid(parentIndices) ||
        tfIndex < 0 || tfIndex > 100000) {
        return false;
    }

    DSFFUnityTRS trs = {};
    if (!ds_ff_read(localTransforms + (uint64_t)tfIndex * sizeof(DSFFUnityTRS),
                    &trs, sizeof(trs))) {
        return false;
    }

    float rx = trs.pos.x;
    float ry = trs.pos.y;
    float rz = trs.pos.z;

    int32_t parentIdx = ds_ff_read_i32(
        parentIndices + (uint64_t)tfIndex * sizeof(int32_t), -1);
    int depth = 0;
    while (parentIdx >= 0 && parentIdx < 100000 && depth < 64) {
        DSFFUnityTRS p = {};
        if (!ds_ff_read(localTransforms + (uint64_t)parentIdx * sizeof(DSFFUnityTRS),
                        &p, sizeof(p))) {
            return false;
        }
        float sx = rx * p.scale.x;
        float sy = ry * p.scale.y;
        float sz = rz * p.scale.z;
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

static bool ds_ff_read_transform_pos_ex(uint64_t managedTransform,
                                        DSFFVec3 *outPos,
                                        uint64_t *outHierarchy,
                                        int32_t *outIndex) {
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
    if (outHierarchy) *outHierarchy = access.hierarchy;
    if (outIndex) *outIndex = access.index;

    uint64_t localTransforms = ds_ff_read_ptr(
        access.hierarchy + kDSFFTransformHierarchyLocalTransformsOffset);
    uint64_t parentIndices = ds_ff_read_ptr(
        access.hierarchy + kDSFFTransformHierarchyParentIndicesOffset);
    return ds_ff_read_hierarchy_pos(localTransforms, parentIndices, access.index, outPos);
}

static bool ds_ff_read_transform_pos(uint64_t managedTransform, DSFFVec3 *outPos) {
    return ds_ff_read_transform_pos_ex(managedTransform, outPos, NULL, NULL);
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
                g_dsffCameraMissCount = 0;
                return true;
            }
        }
        // Debounce transient mid-frame writes / ADS switches so the camera offset
        // never jumps to a different matrix (e.g. previous-frame or shadow matrix).
        if (++g_dsffCameraMissCount < 5) {
            return false;
        }
        g_dsffCameraMissCount = 0;
        g_dsffCameraMatrixDetected = false;
        g_dsffCameraMatrixVerifiedWithLocal = false;
    }

    // Scan nativeCamera + 0x80 .. + 0x400 in a single read (896 bytes) to locate
    // the exact live WorldToClip (ViewProjection) matrix.
    // Prefer the EARLIEST valid offset in Camera (m_WorldToClipMatrix precedes
    // m_PreviousViewProjectionMatrix, avoiding 1-frame lag behind running enemies).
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
                if (u < 0.05f || u > 0.95f || v < 0.05f || v > 0.95f) continue;
                // First valid live WorldToClip matrix wins (earliest offset).
                found = true;
                bestOffset = kScanBase + off;
                bestTransposed = (t != 0);
                memcpy(bestVP, m, sizeof(m));
                break;
            } else if (t == 0) {
                found = true;
                bestOffset = kScanBase + off;
                bestTransposed = false;
                memcpy(bestVP, m, sizeof(m));
                break;
            }
        }
        if (found) break;
    }

    if (found) {
        g_dsffCachedNativeCamera = nativeCamera;
        g_dsffCameraMatrixOffset = bestOffset;
        g_dsffCameraMatrixIsPair = false;
        g_dsffCameraMatrixTransposed = bestTransposed;
        g_dsffCameraMatrixVerifiedWithLocal = (refLocalPos != NULL);
        g_dsffCameraMatrixDetected = true;
        g_dsffCameraMissCount = 0;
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

static void ds_ff_read_il2cpp_class_name(uint64_t objPtr, char *outName, size_t outCap) {
    if (!outName || outCap == 0) return;
    outName[0] = '\0';
    if (!ds_ff_valid(objPtr)) return;
    uint64_t klass = ds_ff_read_ptr(objPtr);
    if (!ds_ff_valid(klass)) return;
    uint64_t namePtr = ds_ff_read_ptr(klass + 0x10ULL); // Il2CppClass_1.name
    if (!ds_ff_valid(namePtr)) return;
    if (!ds_ff_read(namePtr, outName, outCap - 1)) {
        outName[0] = '\0';
        return;
    }
    outName[outCap - 1] = '\0';
}

static bool ds_ff_object_is_typeinfo(uint64_t objPtr, uint64_t typeInfoRva) {
    if (!ds_ff_valid(objPtr) || !ds_ff_valid(g_dsffUnityFrameworkBase) || !typeInfoRva) return false;
    uint64_t targetKlass = ds_ff_read_ptr(g_dsffUnityFrameworkBase + typeInfoRva);
    if (!ds_ff_valid(targetKlass)) return false;
    uint64_t klass = ds_ff_read_ptr(objPtr);
    for (int depth = 0; depth < 8 && ds_ff_valid(klass); depth++) {
        if (klass == targetKlass) return true;
        uint64_t parent = ds_ff_read_ptr(klass + 0x58ULL); // Il2CppClass_1.parent
        if (parent == klass) break;
        klass = parent;
    }
    return false;
}

static bool ds_ff_object_inherits_class(uint64_t objPtr, const char *targetName) {
    if (!ds_ff_valid(objPtr) || !targetName || targetName[0] == '\0') return false;
    uint64_t klass = ds_ff_read_ptr(objPtr);
    for (int depth = 0; depth < 8 && ds_ff_valid(klass); depth++) {
        uint64_t namePtr = ds_ff_read_ptr(klass + 0x10ULL);
        if (ds_ff_valid(namePtr)) {
            char nameBuf[48] = {};
            if (ds_ff_read(namePtr, nameBuf, sizeof(nameBuf) - 1)) {
                nameBuf[sizeof(nameBuf) - 1] = '\0';
                if (strcmp(nameBuf, targetName) == 0) return true;
            }
        }
        uint64_t parent = ds_ff_read_ptr(klass + 0x58ULL); // Il2CppClass_1.parent
        if (parent == klass) break;
        klass = parent;
    }
    return false;
}

static int ds_ff_collect_players_from_queue(uint64_t queuePtr, uint64_t outPlayers[kDSFFMaxPlayers]) {
    if (!ds_ff_valid(queuePtr)) return 0;
    // System.Collections.Generic.Queue<T>: _array (+0x10), _head (+0x18), _tail (+0x1C), _size (+0x20)
    uint64_t arrPtr = ds_ff_read_ptr(queuePtr + 0x10ULL);
    if (!ds_ff_valid(arrPtr)) return 0;

    uint64_t arrLen = ds_ff_read_ptr(arrPtr + kDSFFArrayLengthOffset);
    if (arrLen == 0 || arrLen > 256) return 0;

    int found = 0;
    for (uint64_t i = 0; i < arrLen && found < kDSFFMaxPlayers; i++) {
        uint64_t playerPtr = ds_ff_read_ptr(arrPtr + kDSFFArrayDataOffset + i * sizeof(uint64_t));
        if (!ds_ff_valid(playerPtr) || (playerPtr & 0x7ULL)) continue;
        outPlayers[found++] = playerPtr;
    }
    return found;
}

static void ds_ff_merge_unique_players(uint64_t dst[kDSFFMaxPlayers], int *dstCount,
                                       const uint64_t *src, int srcCount) {
    if (!dst || !dstCount || !src || srcCount <= 0) return;
    for (int i = 0; i < srcCount && *dstCount < kDSFFMaxPlayers; i++) {
        uint64_t p = src[i];
        if (!ds_ff_valid(p)) continue;
        bool dup = false;
        for (int j = 0; j < *dstCount; j++) {
            if (dst[j] == p) { dup = true; break; }
        }
        if (!dup) dst[(*dstCount)++] = p;
    }
}

// Check Player.BCPEOONICPE (BitArrayBoolean at +0xB68):
// m_Value (+0x10), m_InitialValue (+0x14), m_Mode (+0x18: 0=AND_TRUE, 1=OR_TRUE).
// Only check ALIVE(32) | ZoneChange(512) | LEAVING(131072) so enemies behind
// walls (CAMERA/DynamicPVS) still show, while dead/other-zone/leaving ghosts are hidden.
static bool ds_ff_player_is_hidden_by_vis_mask(uint64_t player) {
    uint64_t visObj = ds_ff_read_ptr(player + kDSFFPlayerVisibleMaskObjOffset);
    if (!ds_ff_valid(visObj)) return false;
    uint32_t bits = ds_ff_read_u32(visObj + 0x10ULL, 0xFFFFFFFFu);
    int32_t mode = ds_ff_read_i32(visObj + 0x18ULL, -1);
    static const uint32_t kRequiredVisBits = 32u | 512u | 131072u;
    if (mode == 0) {
        return (bits & kRequiredVisBits) != kRequiredVisBits;
    }
    return false;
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

// Read anatomically exact skeleton by walking EVERY intermediate Unity rig joint
// (Neck, Spine, Clavicles, Knees, Thighs) from Player's cached bone nodes
// (0x718..0x7B0) up through TransformHierarchy.parentIndices to Hips (0x720).
// Named humanoid bone slots resolved from Entity.m_cachedTransformNodeDic (Entity + 0x48)
enum DSFFBoneSlot : int {
    DSFFBoneHead = 0,
    DSFFBoneNeck,
    DSFFBoneSpine1,
    DSFFBoneSpine,
    DSFFBonePelvis,
    DSFFBoneLClav,
    DSFFBoneLArm,
    DSFFBoneLForeArm,
    DSFFBoneLHand,
    DSFFBoneRClav,
    DSFFBoneRArm,
    DSFFBoneRForeArm,
    DSFFBoneRHand,
    DSFFBoneLThigh,
    DSFFBoneLCalf,
    DSFFBoneLFoot,
    DSFFBoneRThigh,
    DSFFBoneRCalf,
    DSFFBoneRFoot,
    DSFFBoneCount
};

typedef struct {
    uint64_t nodePtr[DSFFBoneCount];
    DSFFVec3 pos[DSFFBoneCount];
    bool hasPos[DSFFBoneCount];
} DSFFNamedBones;

static int ds_ff_match_bone_slot(const char *name) {
    if (!name || strncmp(name, "bone_", 5) != 0) return -1;
    const char *s = name + 5;
    if (strcmp(s, "Head") == 0) return DSFFBoneHead;
    if (strcmp(s, "Neck") == 0) return DSFFBoneNeck;
    if (strcmp(s, "Spine1") == 0 || strcmp(s, "Spine01") == 0) return DSFFBoneSpine1;
    if (strcmp(s, "Spine") == 0) return DSFFBoneSpine;
    if (strcmp(s, "Pelvis") == 0 || strcmp(s, "Hips") == 0) return DSFFBonePelvis;
    if (strcmp(s, "LeftClav") == 0) return DSFFBoneLClav;
    if (strcmp(s, "LeftArm") == 0) return DSFFBoneLArm;
    if (strcmp(s, "LeftForeArm") == 0) return DSFFBoneLForeArm;
    if (strcmp(s, "LeftHand") == 0) return DSFFBoneLHand;
    if (strcmp(s, "RightClav") == 0) return DSFFBoneRClav;
    if (strcmp(s, "RightArm") == 0) return DSFFBoneRArm;
    if (strcmp(s, "RightForeArm") == 0) return DSFFBoneRForeArm;
    if (strcmp(s, "RightHand") == 0) return DSFFBoneRHand;
    if (strcmp(s, "LeftLegUpper") == 0) return DSFFBoneLThigh;
    if (strcmp(s, "LeftLeg") == 0) return DSFFBoneLCalf;
    if (strcmp(s, "LeftAnkle") == 0 || strcmp(s, "LeftToe") == 0) return DSFFBoneLFoot;
    if (strcmp(s, "RightLegUpper") == 0) return DSFFBoneRThigh;
    if (strcmp(s, "RightLeg") == 0) return DSFFBoneRCalf;
    if (strcmp(s, "RightAnkle") == 0 || strcmp(s, "RightToe") == 0) return DSFFBoneRFoot;
    return -1;
}

static bool ds_ff_read_named_bones(uint64_t entity, DSFFNamedBones *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    uint64_t dictPtr = ds_ff_read_ptr(entity + kDSFFEntityCachedTransformNodeDicOffset);
    if (!ds_ff_valid(dictPtr)) return false;

    uint64_t entriesPtr = ds_ff_read_ptr(dictPtr + kDSFFDictEntriesOffset);
    int32_t count = ds_ff_read_i32(dictPtr + kDSFFDictCountOffset, 0);
    if (!ds_ff_valid(entriesPtr) || count <= 0) return false;
    int32_t arrLen = ds_ff_read_i32(entriesPtr + kDSFFArrayLengthOffset, 0);
    if (arrLen <= 0) return false;
    int32_t limit = MIN(MIN(count, arrLen), (int32_t)96);

    struct DictEntry {
        int32_t hashCode;
        int32_t next;
        uint64_t key;
        uint64_t value;
    };
    DictEntry entries[96] = {};
    if (!ds_ff_read(entriesPtr + kDSFFArrayDataOffset, entries,
                    (size_t)limit * sizeof(DictEntry))) {
        return false;
    }

    bool anyFound = false;
    char keyBuf[48] = {};
    for (int32_t i = 0; i < limit; i++) {
        if (entries[i].hashCode < 0) continue;
        if (!ds_ff_valid(entries[i].key) || !ds_ff_valid(entries[i].value)) continue;
        ds_ff_read_il2cpp_string(entries[i].key, keyBuf, sizeof(keyBuf));
        int slot = ds_ff_match_bone_slot(keyBuf);
        if (slot < 0) continue;
        // Prefer Ankle over Toe for foot if Ankle was already populated
        if (out->nodePtr[slot] &&
            (strcmp(keyBuf, "bone_LeftToe") == 0 || strcmp(keyBuf, "bone_RightToe") == 0)) {
            continue;
        }
        out->nodePtr[slot] = entries[i].value;
        anyFound = true;
    }
    return anyFound;
}

static bool ds_ff_read_player_head_pos(uint64_t player,
                                       const DSFFNamedBones &named,
                                       DSFFVec3 *outHead) {
    if (!outHead) return false;
    if (named.hasPos[DSFFBoneHead]) {
        *outHead = named.pos[DSFFBoneHead];
        return true;
    }
    if (ds_ff_valid(named.nodePtr[DSFFBoneHead]) &&
        ds_ff_read_transform_node_pos(named.nodePtr[DSFFBoneHead], outHead)) {
        return true;
    }
    // Fallback: scan primaryNodes[0..19] and pick the highest valid joint
    // (0x718 alone is NOT guaranteed to be bone_Head on all character skins).
    uint64_t nodes[20] = {};
    if (ds_ff_read(player + kDSFFPlayerHeadNodeOffset, nodes, sizeof(nodes))) {
        bool found = false;
        DSFFVec3 highest = {};
        for (int i = 0; i < 20; i++) {
            DSFFVec3 p = {};
            bool ok = (i == 13)
                ? ds_ff_read_transform_pos(nodes[i], &p)
                : ds_ff_read_transform_node_pos(nodes[i], &p);
            if (!ok) continue;
            if (!found || p.y > highest.y) {
                highest = p;
                found = true;
            }
        }
        if (found) {
            *outHead = highest;
            return true;
        }
    }
    return false;
}

static void ds_ff_read_player_skeleton(uint64_t player,
                                       const DSFFNamedBones &named,
                                       const float vp[16],
                                       const DSFFVec3 &rootPos,
                                       DSFFProjectedPlayer &dst) {
    dst.boneSegCount = 0;
    dst.hasSkelHead = false;
    dst.skelHeadU = 0.0f;
    dst.skelHeadV = 0.0f;
    dst.skelHeadR = 0.0f;

    // 1. Primary path: exact named humanoid bones from Entity.m_cachedTransformNodeDic.
    DSFFVec3 bPos[DSFFBoneCount] = {};
    float bU[DSFFBoneCount] = {};
    float bV[DSFFBoneCount] = {};
    bool bValid[DSFFBoneCount] = {};
    bool bProj[DSFFBoneCount] = {};
    int namedValidCount = 0;

    for (int s = 0; s < DSFFBoneCount; s++) {
        if (named.hasPos[s]) {
            bPos[s] = named.pos[s];
            bValid[s] = true;
        } else if (ds_ff_valid(named.nodePtr[s])) {
            bValid[s] = ds_ff_read_transform_node_pos(named.nodePtr[s], &bPos[s]);
        }
        if (bValid[s]) {
            // Reject outliers far from player root (> 2.3m)
            float dx = bPos[s].x - rootPos.x;
            float dy = bPos[s].y - (rootPos.y + 0.9f);
            float dz = bPos[s].z - rootPos.z;
            if (dx * dx + dy * dy + dz * dz > (2.3f * 2.3f)) {
                bValid[s] = false;
                continue;
            }
            namedValidCount++;
            bProj[s] = ds_ff_project_world_to_screen(vp, bPos[s], &bU[s], &bV[s]) &&
                       bU[s] >= -0.35f && bU[s] <= 1.35f &&
                       bV[s] >= -0.35f && bV[s] <= 1.35f;
        }
    }

    // Set 3D-perspective-scaled head circle from exact bone_Head!
    if (bValid[DSFFBoneHead]) {
        const DSFFVec3 &hp = bPos[DSFFBoneHead];
        DSFFVec3 headCenter = { hp.x, hp.y + 0.08f, hp.z };
        DSFFVec3 headTop = { hp.x, hp.y + 0.21f, hp.z };
        float cu = 0.0f, cv = 0.0f, tu = 0.0f, tv = 0.0f;
        if (ds_ff_project_world_to_screen(vp, headCenter, &cu, &cv) &&
            ds_ff_project_world_to_screen(vp, headTop, &tu, &tv) &&
            cu >= -0.25f && cu <= 1.25f && cv >= -0.25f && cv <= 1.25f) {
            dst.hasSkelHead = true;
            dst.skelHeadU = cu;
            dst.skelHeadV = cv;
            dst.skelHeadR = fabsf(cv - tv);
        }
    }

    auto addNamedChain = [&](const int *slots, int count) {
        int prev = -1;
        for (int i = 0; i < count; i++) {
            int cur = slots[i];
            if (!bValid[cur] || !bProj[cur]) continue;
            if (prev >= 0 && dst.boneSegCount < kDSFFMaxBoneSegments) {
                float dx = bPos[prev].x - bPos[cur].x;
                float dy = bPos[prev].y - bPos[cur].y;
                float dz = bPos[prev].z - bPos[cur].z;
                float dSq = dx * dx + dy * dy + dz * dz;
                if (dSq > (0.01f * 0.01f) && dSq < (1.20f * 1.20f)) {
                    DSFFBoneSeg &seg = dst.boneSegs[dst.boneSegCount++];
                    seg.u1 = bU[prev]; seg.v1 = bV[prev];
                    seg.u2 = bU[cur];  seg.v2 = bV[cur];
                }
            }
            prev = cur;
        }
    };

    if (namedValidCount >= 4) {
        const int spineChain[] = { DSFFBoneHead, DSFFBoneNeck, DSFFBoneSpine1, DSFFBoneSpine, DSFFBonePelvis };
        const int lArmChain[]  = { DSFFBoneNeck, DSFFBoneLClav, DSFFBoneLArm, DSFFBoneLForeArm, DSFFBoneLHand };
        const int rArmChain[]  = { DSFFBoneNeck, DSFFBoneRClav, DSFFBoneRArm, DSFFBoneRForeArm, DSFFBoneRHand };
        const int lArmAlt[]    = { DSFFBoneSpine1, DSFFBoneLClav, DSFFBoneLArm, DSFFBoneLForeArm, DSFFBoneLHand };
        const int rArmAlt[]    = { DSFFBoneSpine1, DSFFBoneRClav, DSFFBoneRArm, DSFFBoneRForeArm, DSFFBoneRHand };
        const int lLegChain[]  = { DSFFBonePelvis, DSFFBoneLThigh, DSFFBoneLCalf, DSFFBoneLFoot };
        const int rLegChain[]  = { DSFFBonePelvis, DSFFBoneRThigh, DSFFBoneRCalf, DSFFBoneRFoot };

        addNamedChain(spineChain, 5);
        addNamedChain(bValid[DSFFBoneNeck] ? lArmChain : lArmAlt, 5);
        addNamedChain(bValid[DSFFBoneNeck] ? rArmChain : rArmAlt, 5);
        addNamedChain(lLegChain, 4);
        addNamedChain(rLegChain, 4);
        if (dst.boneSegCount >= 4) {
            return;
        }
    }

    // 2. Fallback path: walk TransformHierarchy parent chains for primaryNodes[0..19]
    //    using the true LCA root and picking the highest bone as Head if bone_Head wasn't named.
    uint64_t primaryNodes[20] = {};
    if (!ds_ff_read(player + kDSFFPlayerHeadNodeOffset, primaryNodes, sizeof(primaryNodes))) {
        return;
    }

    auto readAccess = [&](uint64_t ptr, bool isDirectTransform,
                          uint64_t *outHier, int32_t *outIdx) -> bool {
        if (!ds_ff_valid(ptr)) return false;
        uint64_t managedTf = isDirectTransform
            ? ptr : ds_ff_read_ptr(ptr + kDSFFTransformNodeTransformOffset);
        if (!ds_ff_valid(managedTf)) return false;
        uint64_t nativeTf = ds_ff_read_ptr(managedTf + kDSFFUnityObjectCachedPtrOffset);
        if (!ds_ff_valid(nativeTf)) return false;
        struct {
            uint64_t hierarchy;
            int32_t index;
            int32_t pad;
        } access = {};
        if (!ds_ff_read(nativeTf + kDSFFNativeTransformAccessOffset, &access, sizeof(access))) {
            return false;
        }
        if (!ds_ff_valid(access.hierarchy) || access.index < 0 || access.index > 100000) {
            return false;
        }
        *outHier = access.hierarchy;
        *outIdx = access.index;
        return true;
    };

    uint64_t rigHierarchy = 0;
    int32_t pelvisIdx = -1;
    if (ds_ff_valid(named.nodePtr[DSFFBonePelvis])) {
        readAccess(named.nodePtr[DSFFBonePelvis], false, &rigHierarchy, &pelvisIdx);
    }
    if (!ds_ff_valid(rigHierarchy)) {
        for (int i = 0; i < 20; i++) {
            if (readAccess(primaryNodes[i], i == 13, &rigHierarchy, &pelvisIdx)) break;
        }
    }
    if (!ds_ff_valid(rigHierarchy)) return;

    uint64_t localTransforms = ds_ff_read_ptr(
        rigHierarchy + kDSFFTransformHierarchyLocalTransformsOffset);
    uint64_t parentIndices = ds_ff_read_ptr(
        rigHierarchy + kDSFFTransformHierarchyParentIndicesOffset);
    if (!ds_ff_valid(localTransforms) || !ds_ff_valid(parentIndices)) return;

    struct JointCache {
        int32_t tfIndex;
        DSFFVec3 pos;
        float u, v;
        bool valid;
        bool projected;
    };
    JointCache joints[96] = {};
    int jointCount = 0;

    auto getJoint = [&](int32_t tfIdx) -> const JointCache * {
        for (int k = 0; k < jointCount; k++) {
            if (joints[k].tfIndex == tfIdx) return &joints[k];
        }
        if (jointCount >= 96) return NULL;
        JointCache &j = joints[jointCount++];
        j.tfIndex = tfIdx;
        j.valid = ds_ff_read_hierarchy_pos(localTransforms, parentIndices, tfIdx, &j.pos);
        j.projected = false;
        if (j.valid) {
            j.projected = ds_ff_project_world_to_screen(vp, j.pos, &j.u, &j.v) &&
                          j.u >= -0.35f && j.u <= 1.35f &&
                          j.v >= -0.35f && j.v <= 1.35f;
        }
        return &j;
    };

    // Find LCA of the highest node and lowest node among primaryNodes + named bones
    int32_t highIdx = -1, lowIdx = -1;
    float highY = -1e9f, lowY = 1e9f;
    int32_t seedNodes[32] = {};
    int seedCount = 0;
    for (int s = 0; s < DSFFBoneCount && seedCount < 32; s++) {
        uint64_t h = 0; int32_t idx = -1;
        if (readAccess(named.nodePtr[s], false, &h, &idx) && h == rigHierarchy) {
            seedNodes[seedCount++] = idx;
        }
    }
    for (int i = 0; i < 20 && seedCount < 32; i++) {
        uint64_t h = 0; int32_t idx = -1;
        if (readAccess(primaryNodes[i], i == 13, &h, &idx) && h == rigHierarchy) {
            seedNodes[seedCount++] = idx;
        }
    }
    for (int i = 0; i < seedCount; i++) {
        const JointCache *jc = getJoint(seedNodes[i]);
        if (!jc || !jc->valid) continue;
        float dx = jc->pos.x - rootPos.x;
        float dz = jc->pos.z - rootPos.z;
        if (dx * dx + dz * dz > 2.25f) continue;
        if (jc->pos.y > highY) { highY = jc->pos.y; highIdx = seedNodes[i]; }
        if (jc->pos.y < lowY)  { lowY = jc->pos.y;  lowIdx = seedNodes[i]; }
    }

    int32_t rigRootIndex = pelvisIdx;
    if (highIdx >= 0 && lowIdx >= 0 && highIdx != lowIdx) {
        int32_t highAnc[20] = {};
        int highAncCount = 0;
        int32_t cur = highIdx;
        for (int h = 0; h < 20 && cur >= 0 && cur < 100000; h++) {
            highAnc[highAncCount++] = cur;
            int32_t next = ds_ff_read_i32(parentIndices + (uint64_t)cur * sizeof(int32_t), -1);
            if (next == cur) break;
            cur = next;
        }
        cur = lowIdx;
        bool foundLca = false;
        for (int h = 0; h < 20 && cur >= 0 && cur < 100000 && !foundLca; h++) {
            for (int k = 0; k < highAncCount; k++) {
                if (highAnc[k] == cur) {
                    rigRootIndex = cur;
                    foundLca = true;
                    break;
                }
            }
            int32_t next = ds_ff_read_i32(parentIndices + (uint64_t)cur * sizeof(int32_t), -1);
            if (next == cur) break;
            cur = next;
        }
    }

    struct EdgeKey { int32_t a, b; };
    EdgeKey usedEdges[kDSFFMaxBoneSegments] = {};
    int usedEdgeCount = 0;
    auto addEdge = [&](int32_t idxA, int32_t idxB) {
        if (idxA == idxB || dst.boneSegCount >= kDSFFMaxBoneSegments) return;
        int32_t lo = MIN(idxA, idxB), hi = MAX(idxA, idxB);
        for (int e = 0; e < usedEdgeCount; e++) {
            if (usedEdges[e].a == lo && usedEdges[e].b == hi) return;
        }
        const JointCache *ja = getJoint(idxA);
        const JointCache *jb = getJoint(idxB);
        if (!ja || !jb || !ja->valid || !jb->valid || !ja->projected || !jb->projected) return;
        float dx = ja->pos.x - jb->pos.x, dy = ja->pos.y - jb->pos.y, dz = ja->pos.z - jb->pos.z;
        if (dx * dx + dy * dy + dz * dz > (0.90f * 0.90f)) return;
        usedEdges[usedEdgeCount++] = { lo, hi };
        DSFFBoneSeg &seg = dst.boneSegs[dst.boneSegCount++];
        seg.u1 = ja->u; seg.v1 = ja->v;
        seg.u2 = jb->u; seg.v2 = jb->v;
    };

    for (int i = 0; i < seedCount; i++) {
        int32_t startIdx = seedNodes[i];
        if (startIdx == rigRootIndex) continue;
        int32_t chain[16] = {};
        int chainLen = 0;
        int32_t cur = startIdx;
        bool reachedRoot = false;
        for (int hop = 0; hop < 16 && cur >= 0 && cur < 100000; hop++) {
            chain[chainLen++] = cur;
            if (cur == rigRootIndex) { reachedRoot = true; break; }
            int32_t next = ds_ff_read_i32(parentIndices + (uint64_t)cur * sizeof(int32_t), -1);
            if (next == cur) break;
            cur = next;
        }
        if (!reachedRoot || chainLen < 2) continue;
        const JointCache *leaf = getJoint(chain[0]);
        if (!leaf || !leaf->valid) continue;
        float ldx = leaf->pos.x - rootPos.x;
        float ldy = leaf->pos.y - (rootPos.y + 0.9f);
        float ldz = leaf->pos.z - rootPos.z;
        if (ldx * ldx + ldy * ldy + ldz * ldz > (1.80f * 1.80f)) continue;

        int32_t prevKept = chain[0];
        const JointCache *prevJoint = leaf;
        for (int c = 1; c < chainLen; c++) {
            int32_t nextIdx = chain[c];
            const JointCache *nextJoint = getJoint(nextIdx);
            if (!nextJoint || !nextJoint->valid) continue;
            float ddx = nextJoint->pos.x - prevJoint->pos.x;
            float ddy = nextJoint->pos.y - prevJoint->pos.y;
            float ddz = nextJoint->pos.z - prevJoint->pos.z;
            if (nextIdx != rigRootIndex &&
                (ddx * ddx + ddy * ddy + ddz * ddz) < (0.03f * 0.03f)) {
                continue;
            }
            addEdge(prevKept, nextIdx);
            prevKept = nextIdx;
            prevJoint = nextJoint;
        }
    }

    if (!dst.hasSkelHead && highIdx >= 0) {
        const JointCache *hj = getJoint(highIdx);
        if (hj && hj->valid) {
            DSFFVec3 headCenter = { hj->pos.x, hj->pos.y + 0.08f, hj->pos.z };
            DSFFVec3 headTop = { hj->pos.x, hj->pos.y + 0.21f, hj->pos.z };
            float cu = 0.0f, cv = 0.0f, tu = 0.0f, tv = 0.0f;
            if (ds_ff_project_world_to_screen(vp, headCenter, &cu, &cv) &&
                ds_ff_project_world_to_screen(vp, headTop, &tu, &tv) &&
                cu >= -0.25f && cu <= 1.25f && cv >= -0.25f && cv <= 1.25f) {
                dst.hasSkelHead = true;
                dst.skelHeadU = cu;
                dst.skelHeadV = cv;
                dst.skelHeadR = fabsf(cv - tv);
            }
        }
    }
}

static void ds_ff_read_player_weapon(uint64_t player, uint64_t priPool,
                                     char *outBuf, size_t outCap) {
    if (!outBuf || outCap == 0) return;
    outBuf[0] = '\0';

    uint64_t weapon = ds_ff_read_ptr(player + kDSFFPlayerActiveWeaponOffset);
    if (!ds_ff_valid(weapon)) {
        weapon = ds_ff_read_ptr(player + kDSFFPlayerFallbackWeaponOffset);
    }

    char raw[64] = {};
    uint32_t itemId = 0;
    if (ds_ff_valid(weapon)) {
        uint64_t namePtr = ds_ff_read_ptr(weapon + kDSFFWeaponNameStrOffset);
        ds_ff_read_il2cpp_string(namePtr, raw, sizeof(raw));
        itemId = ds_ff_read_u32(weapon + kDSFFWeaponItemIdOffset, 0);
    }
    if (itemId == 0 && ds_ff_valid(priPool)) {
        int32_t priItem = 0;
        if (ds_ff_read_pri_i32(priPool, kDSFFPriItemOnHandIndex, &priItem) && priItem > 0) {
            itemId = (uint32_t)priItem;
        }
    }

    if (raw[0] != '\0') {
        const char *clean = raw;
        if (strncmp(clean, "WEAPON_", 7) == 0) clean += 7;
        else if (strncmp(clean, "Weapon_", 7) == 0) clean += 7;
        else if (strncmp(clean, "ITEM_", 5) == 0) clean += 5;
        strlcpy(outBuf, clean, outCap);
        return;
    }

    if (itemId != 0) {
        snprintf(outBuf, outCap, "WPN %u", itemId);
    } else {
        strlcpy(outBuf, "Fist", outCap);
    }
}

#pragma mark - Free Fire Silent Aim (HitObjectInfo patch)

static inline bool ds_ff_vec3_finite(const DSFFVec3 &v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z);
}

static bool ds_ff_patch_hit_info(uint64_t hitInfo,
                                 const DSFFVec3 &fallbackOrigin,
                                 uint64_t targetCollider,
                                 const DSFFVec3 &targetHeadPos) {
    if (!ds_ff_valid(hitInfo) || !ds_ff_vec3_finite(targetHeadPos)) return false;

    DSFFVec3 startPos = fallbackOrigin;
    DSFFVec3 existingStart = {};
    if (ds_ff_read(hitInfo + kDSFFHitInfoStartPosOffset, &existingStart, sizeof(existingStart)) &&
        ds_ff_vec3_finite(existingStart)) {
        float ox = existingStart.x - fallbackOrigin.x;
        float oy = existingStart.y - fallbackOrigin.y;
        float oz = existingStart.z - fallbackOrigin.z;
        float originDeltaSq = ox * ox + oy * oy + oz * oz;
        if (originDeltaSq < 25.0f) {
            startPos = existingStart;
        }
    }
    if (!ds_ff_vec3_finite(startPos)) return false;

    float dx = targetHeadPos.x - startPos.x;
    float dy = targetHeadPos.y - startPos.y;
    float dz = targetHeadPos.z - startPos.z;
    float dist = sqrtf(dx * dx + dy * dy + dz * dz);
    if (!isfinite(dist) || dist < 0.2f || dist > 450.0f) return false;

    float invDist = 1.0f / dist;
    DSFFVec3 rayDir = { dx * invDist, dy * invDist, dz * invDist };
    DSFFVec3 hitNormal = { -rayDir.x, -rayDir.y, -rayDir.z };

    // Auto-detect whether JNHPMNJDKEN + 0x4C stores a unit ray direction or an end point.
    DSFFVec3 existingRayOrEnd = {};
    bool slot4CIsUnitDir = true;
    if (ds_ff_read(hitInfo + kDSFFHitInfoRayDirOrEndOffset,
                   &existingRayOrEnd, sizeof(existingRayOrEnd)) &&
        ds_ff_vec3_finite(existingRayOrEnd)) {
        float magSq = existingRayOrEnd.x * existingRayOrEnd.x +
                      existingRayOrEnd.y * existingRayOrEnd.y +
                      existingRayOrEnd.z * existingRayOrEnd.z;
        if (magSq > 4.0f) {
            slot4CIsUnitDir = false;
        }
    }

    if (ds_ff_valid(targetCollider)) {
        ds_ff_write(hitInfo + kDSFFHitInfoColliderOffset, &targetCollider, sizeof(targetCollider));
    }
    ds_ff_write(hitInfo + kDSFFHitInfoPointOffset, &targetHeadPos, sizeof(targetHeadPos));
    ds_ff_write(hitInfo + kDSFFHitInfoNormalOffset, &hitNormal, sizeof(hitNormal));
    ds_ff_write(hitInfo + kDSFFHitInfoStartPosOffset, &startPos, sizeof(startPos));
    const DSFFVec3 &slot4CVal = slot4CIsUnitDir ? rayDir : targetHeadPos;
    ds_ff_write(hitInfo + kDSFFHitInfoRayDirOrEndOffset, &slot4CVal, sizeof(slot4CVal));
    ds_ff_write(hitInfo + kDSFFHitInfoDistanceOffset, &dist, sizeof(dist));
    int32_t bodyPart = kDSFFHitBodyPartHead;
    ds_ff_write(hitInfo + kDSFFHitInfoBodyPartOffset, &bodyPart, sizeof(bodyPart));
    return true;
}

static bool ds_ff_quat_is_unit(const DSFFVec4 &q) {
    if (!isfinite(q.x) || !isfinite(q.y) || !isfinite(q.z) || !isfinite(q.w)) return false;
    float magSq = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w;
    return magSq > 0.90f && magSq < 1.10f;
}

// Unity left-handed Y-up Quaternion.LookRotation(forward, up={0,1,0})
static bool ds_ff_look_rotation(const DSFFVec3 &dir, DSFFVec4 *outQuat) {
    if (!outQuat || !ds_ff_vec3_finite(dir)) return false;
    float len = sqrtf(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z);
    if (!isfinite(len) || len < 1e-4f) return false;
    float fx = dir.x / len, fy = dir.y / len, fz = dir.z / len;

    // right = normalize(cross((0, 1, 0), forward)) = normalize((fz, 0, -fx))
    float rx = fz, ry = 0.0f, rz = -fx;
    float rLen = sqrtf(rx * rx + rz * rz);
    if (rLen < 1e-4f) {
        rx = 1.0f; ry = 0.0f; rz = 0.0f;
    } else {
        rx /= rLen; rz /= rLen;
    }

    // orthoUp = cross(forward, right)
    float ux = fy * rz - fz * ry;
    float uy = fz * rx - fx * rz;
    float uz = fx * ry - fy * rx;

    float m00 = rx, m01 = ux, m02 = fx;
    float m10 = ry, m11 = uy, m12 = fy;
    float m20 = rz, m21 = uz, m22 = fz;

    DSFFVec4 q = {};
    float trace = m00 + m11 + m22;
    if (trace > 0.0f) {
        float s = sqrtf(trace + 1.0f) * 2.0f;
        q.w = 0.25f * s;
        q.x = (m21 - m12) / s;
        q.y = (m02 - m20) / s;
        q.z = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
        float s = sqrtf(1.0f + m00 - m11 - m22) * 2.0f;
        q.w = (m21 - m12) / s;
        q.x = 0.25f * s;
        q.y = (m01 + m10) / s;
        q.z = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = sqrtf(1.0f + m11 - m00 - m22) * 2.0f;
        q.w = (m02 - m20) / s;
        q.x = (m01 + m10) / s;
        q.y = 0.25f * s;
        q.z = (m12 + m21) / s;
    } else {
        float s = sqrtf(1.0f + m22 - m00 - m11) * 2.0f;
        q.w = (m10 - m01) / s;
        q.x = (m02 + m20) / s;
        q.y = (m12 + m21) / s;
        q.z = 0.25f * s;
    }
    if (!ds_ff_quat_is_unit(q)) return false;
    *outQuat = q;
    return true;
}

static uint64_t ds_ff_read_fire_cmd(uint64_t localPlayer) {
    if (!ds_ff_valid(localPlayer)) return 0;
    uint64_t work1 = ds_ff_read_ptr(localPlayer + kDSFFPlayerWorkData1Offset);
    if (ds_ff_valid(work1)) {
        uint64_t cmd = ds_ff_read_ptr(work1 + kDSFFWorkData1FireCmdOffset);
        if (ds_ff_valid(cmd)) return cmd;
    }
    uint64_t work2 = ds_ff_read_ptr(localPlayer + kDSFFPlayerWorkData2Offset);
    if (ds_ff_valid(work2)) {
        uint64_t cmd = ds_ff_read_ptr(work2 + kDSFFWorkData2FireCmdOffset);
        if (ds_ff_valid(cmd)) return cmd;
    }
    return 0;
}

static bool ds_ff_is_local_firing(uint64_t localPlayer, uint64_t localPri) {
    if (!ds_ff_valid(localPlayer)) return false;
    bool firing = false;
    uint64_t fireCmd = ds_ff_read_fire_cmd(localPlayer);
    if (ds_ff_valid(fireCmd)) {
        int32_t state = ds_ff_read_i32(fireCmd + kDSFFFireCmdStateOffset, 0);
        if (state == 1) firing = true; // JDGEPLPBDMC.IHLJOKDAFNO.FIRING
    }
    if (ds_ff_valid(localPri)) {
        int32_t fStatus = 0;
        if (ds_ff_read_pri_i32(localPri, kDSFFPriFiringStatusIndex, &fStatus) && fStatus != 0) {
            firing = true;
        }
    }
    float btnTime = 0.0f;
    if (ds_ff_read(localPlayer + kDSFFPlayerLastFireBtnDownTimeOffset, &btnTime, sizeof(btnTime)) &&
        isfinite(btnTime) && btnTime > 0.0f) {
        if (g_dsffLastFireBtnDownTime > 0.0f && fabsf(btnTime - g_dsffLastFireBtnDownTime) > 1e-4f) {
            g_dsffFirePulseUntil = CFAbsoluteTimeGetCurrent() + 0.22;
        }
        g_dsffLastFireBtnDownTime = btnTime;
    }
    if (CFAbsoluteTimeGetCurrent() < g_dsffFirePulseUntil) {
        firing = true;
    }
    return firing;
}

// Aimbot (fire-lock): rotates LocalPlayer's main aim quaternions while firing.
static bool ds_ff_apply_aimbot(uint64_t localPlayer,
                               const DSFFVec3 &camOrigin,
                               const DSFFVec3 &localOrigin,
                               const DSFFVec3 &targetHeadPos,
                               bool isFiring) {
    if (!isFiring || !ds_ff_valid(localPlayer) || !ds_ff_vec3_finite(targetHeadPos)) return false;
    DSFFVec3 aimOrigin = ds_ff_vec3_finite(camOrigin) ? camOrigin : localOrigin;
    DSFFVec3 dir = {
        targetHeadPos.x - aimOrigin.x,
        targetHeadPos.y - aimOrigin.y,
        targetHeadPos.z - aimOrigin.z
    };
    DSFFVec4 aimQuat = {};
    if (!ds_ff_look_rotation(dir, &aimQuat)) return false;

    bool wrote = false;
    const uint64_t quatOffsets[3] = {
        kDSFFPlayerAimRotPrimaryOffset,
        kDSFFPlayerAimRotBackingOffset,
        kDSFFPlayerCurrentAimRotOffset,
    };
    for (int i = 0; i < 3; i++) {
        DSFFVec4 curQ = {};
        if (ds_ff_read(localPlayer + quatOffsets[i], &curQ, sizeof(curQ)) &&
            ds_ff_quat_is_unit(curQ)) {
            if (ds_ff_write(localPlayer + quatOffsets[i], &aimQuat, sizeof(aimQuat))) {
                wrote = true;
            }
        }
    }
    return wrote;
}

static void ds_ff_clear_silent_aux_flag(uint64_t localPlayer) {
    if (!ds_ff_valid(localPlayer)) return;
    uint8_t cur = ds_ff_read_u8(localPlayer + kDSFFPlayerNextFireAuxOffset, 0);
    if (cur != 0) {
        uint8_t zero = 0;
        ds_ff_write(localPlayer + kDSFFPlayerNextFireAuxOffset, &zero, sizeof(zero));
    }
}

// True Silent Aim (bullet tracking, ZERO camera/crosshair movement):
// Redirects the bullet ray inside Player -> BFLJELIKOKO (0x8A0) -> JDGEPLPBDMC (0x28)
// without touching any camera or aim-rotation quaternion (0x5C8/0x68C/0x6A8/0x1C94).
static bool ds_ff_patch_fire_cmd(uint64_t fireCmd,
                                 const DSFFVec3 &fallbackOrigin,
                                 const DSFFVec3 &targetHeadPos) {
    if (!ds_ff_valid(fireCmd) || !ds_ff_vec3_finite(targetHeadPos)) return false;

    DSFFVec3 v20 = {}, v2C = {}, v38 = {};
    bool ok20 = ds_ff_read(fireCmd + kDSFFFireCmdVec20Offset, &v20, sizeof(v20)) && ds_ff_vec3_finite(v20);
    bool ok2C = ds_ff_read(fireCmd + kDSFFFireCmdVec2COffset, &v2C, sizeof(v2C)) && ds_ff_vec3_finite(v2C);
    bool ok38 = ds_ff_read(fireCmd + kDSFFFireCmdVec38Offset, &v38, sizeof(v38)) && ds_ff_vec3_finite(v38);

    auto distSqTo = [](const DSFFVec3 &a, const DSFFVec3 &b) -> float {
        float dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
        return dx * dx + dy * dy + dz * dz;
    };
    auto isUnitVec = [](const DSFFVec3 &v) -> bool {
        float m2 = v.x * v.x + v.y * v.y + v.z * v.z;
        return m2 > 0.75f && m2 < 1.25f;
    };

    // Identify which Vector3 slot currently holds the ray StartPosition (near localOrigin/camera).
    DSFFVec3 startPos = fallbackOrigin;
    int startSlot = -1;
    if (ok38 && distSqTo(v38, fallbackOrigin) < 100.0f) {
        startPos = v38; startSlot = 0x38;
    } else if (ok20 && distSqTo(v20, fallbackOrigin) < 100.0f) {
        startPos = v20; startSlot = 0x20;
    } else if (ok2C && distSqTo(v2C, fallbackOrigin) < 100.0f) {
        startPos = v2C; startSlot = 0x2C;
    }

    float dx = targetHeadPos.x - startPos.x;
    float dy = targetHeadPos.y - startPos.y;
    float dz = targetHeadPos.z - startPos.z;
    float dist = sqrtf(dx * dx + dy * dy + dz * dz);
    if (!isfinite(dist) || dist < 0.2f || dist > 450.0f) return false;
    DSFFVec3 unitDir = { dx / dist, dy / dist, dz / dist };

    bool wrote = false;
    if (startSlot == 0x38) {
        // Classic Free Fire sAim layout: 0x38 = StartPos, 0x2C = Direction (unit or delta).
        const DSFFVec3 &dirVal = (ok2C && isUnitVec(v2C)) ? unitDir
                               : DSFFVec3{ dx, dy, dz };
        wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec2COffset, &dirVal, sizeof(dirVal)) || wrote;
        if (ok20 && !isUnitVec(v20) && distSqTo(v20, fallbackOrigin) >= 100.0f) {
            ds_ff_write(fireCmd + kDSFFFireCmdVec20Offset, &targetHeadPos, sizeof(targetHeadPos));
        }
    } else if (startSlot == 0x20) {
        if (ok2C && isUnitVec(v2C)) {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec2COffset, &unitDir, sizeof(unitDir)) || wrote;
        } else {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec2COffset, &targetHeadPos, sizeof(targetHeadPos)) || wrote;
        }
        if (ok38 && isUnitVec(v38)) {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec38Offset, &unitDir, sizeof(unitDir)) || wrote;
        } else if (ok38) {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec38Offset, &targetHeadPos, sizeof(targetHeadPos)) || wrote;
        }
    } else if (startSlot == 0x2C) {
        if (ok38 && isUnitVec(v38)) {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec38Offset, &unitDir, sizeof(unitDir)) || wrote;
        } else {
            wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec38Offset, &targetHeadPos, sizeof(targetHeadPos)) || wrote;
        }
    } else {
        // Fallback when slots are zeroed between shots: write classic 0x38=start, 0x2C=unitDir.
        ds_ff_write(fireCmd + kDSFFFireCmdVec38Offset, &startPos, sizeof(startPos));
        wrote = ds_ff_write(fireCmd + kDSFFFireCmdVec2COffset, &unitDir, sizeof(unitDir));
    }
    return wrote;
}

static bool ds_ff_apply_silent_aim(uint64_t localPlayer,
                                   const DSFFVec3 &camOrigin,
                                   const DSFFVec3 &localOrigin,
                                   uint64_t targetEntity,
                                   uint64_t targetCollider,
                                   const DSFFVec3 &targetHeadPos) {
    if (!ds_ff_valid(localPlayer) || !ds_ff_valid(targetEntity)) return false;
    if (!ds_ff_vec3_finite(targetHeadPos)) return false;

    // Never leave NextFireActionFromAuxButton set (that moves the camera).
    ds_ff_clear_silent_aux_flag(localPlayer);

    DSFFVec3 origin = ds_ff_vec3_finite(camOrigin) ? camOrigin : localOrigin;
    bool patched = false;

    uint64_t work1 = ds_ff_read_ptr(localPlayer + kDSFFPlayerWorkData1Offset);
    uint64_t cmd1 = ds_ff_valid(work1) ? ds_ff_read_ptr(work1 + kDSFFWorkData1FireCmdOffset) : 0;
    if (ds_ff_valid(cmd1)) {
        patched = ds_ff_patch_fire_cmd(cmd1, origin, targetHeadPos) || patched;
    }
    uint64_t work2 = ds_ff_read_ptr(localPlayer + kDSFFPlayerWorkData2Offset);
    uint64_t cmd2 = ds_ff_valid(work2) ? ds_ff_read_ptr(work2 + kDSFFWorkData2FireCmdOffset) : 0;
    if (ds_ff_valid(cmd2) && cmd2 != cmd1) {
        patched = ds_ff_patch_fire_cmd(cmd2, origin, targetHeadPos) || patched;
    }

    // Also reinforce LastAimingInfoFromWeapon (0xF18) & LastAimingTargetFromWeapon (0xF30).
    uint64_t hitInfo = ds_ff_read_ptr(localPlayer + kDSFFPlayerLastAimInfoOffset);
    if (ds_ff_valid(hitInfo)) {
        ds_ff_patch_hit_info(hitInfo, localOrigin, targetCollider, targetHeadPos);
    }
    if (patched) {
        ds_ff_write(localPlayer + kDSFFPlayerLastAimTargetOffset, &targetEntity, sizeof(targetEntity));
        uint8_t adjusted = 0;
        ds_ff_write(localPlayer + kDSFFPlayerLastAimAdjustedOffset, &adjusted, sizeof(adjusted));
    }
    return patched;
}

#pragma mark - Free Fire Main Tick

static void ds_ff_tick(void) {
    bool wantEsp = ds_ff_esp_enabled();
    bool wantAimbot = ds_ff_aimbot_enabled();
    bool wantSilent = ds_ff_silent_aim_enabled();
    bool wantAimOrSilent = wantAimbot || wantSilent;
    if (!wantEsp && !wantAimOrSilent) {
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

    // 3. LocalPlayer, LocalTeam mates, LocalFactionId, LocalTrainingZone, and LocalPosition
    uint64_t localPlayer = ds_ff_read_ptr(match + kDSFFMatchLocalPlayerOffset);
    int32_t localFactionId = -1;
    int32_t localTrainingZone = -1;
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
            int32_t tzVal = -1;
            if (ds_ff_read_pri_i32(localPri, kDSFFPriTrainingZoneIndex, &tzVal) && tzVal > 0) {
                localTrainingZone = tzVal;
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

    // 5. Collect players (merge byte dict, ID dict, player lists + Training Ground dummies)
    uint64_t rawPlayers[kDSFFMaxPlayers] = {};
    int rawCount = 0;
    {
        uint64_t tmp[kDSFFMaxPlayers] = {};
        int n = ds_ff_collect_players_from_byte_dict(
            ds_ff_read_ptr(match + kDSFFMatchPlayersByByteDictOffset), tmp);
        ds_ff_merge_unique_players(rawPlayers, &rawCount, tmp, n);

        n = ds_ff_collect_players_from_id_dict(
            ds_ff_read_ptr(match + kDSFFMatchPlayersByIdDictOffset), tmp);
        ds_ff_merge_unique_players(rawPlayers, &rawCount, tmp, n);

        n = ds_ff_collect_players_from_id_dict(
            ds_ff_read_ptr(match + kDSFFMatchPlayersExtraDictOffset), tmp);
        ds_ff_merge_unique_players(rawPlayers, &rawCount, tmp, n);

        n = ds_ff_collect_players_from_list(
            ds_ff_read_ptr(match + kDSFFMatchPlayerListOffset), tmp);
        ds_ff_merge_unique_players(rawPlayers, &rawCount, tmp, n);

        n = ds_ff_collect_players_from_list(
            ds_ff_read_ptr(match + kDSFFMatchPlayerList2Offset), tmp);
        ds_ff_merge_unique_players(rawPlayers, &rawCount, tmp, n);
    }

    // Collect Training Ground shooting-range dummies (Player_TrainingHumanTarget / _Stand)
    // Match via exact TypeInfo pointer from DUMPFF/script.json (plus class-name fallback).
    uint64_t dummyPlayers[kDSFFMaxPlayers] = {};
    int dummyCount = 0;
    bool isOnlineTraining = ds_ff_object_is_typeinfo(matchGame, kDSFFTrainingOnlineTypeInfoRva) ||
                            ds_ff_object_inherits_class(matchGame, "EIJPMNHLIFK");
    bool isOfflineTraining = !isOnlineTraining &&
                             (ds_ff_object_is_typeinfo(matchGame, kDSFFTrainingOfflineTypeInfoRva) ||
                              ds_ff_object_inherits_class(matchGame, "BCNDIAAEEGK"));
    if (isOnlineTraining) {
        uint64_t tmp[kDSFFMaxPlayers] = {};
        int n = ds_ff_collect_players_from_list(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOnlineStandListOffset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
        n = ds_ff_collect_players_from_queue(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOnlineQueue1Offset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
        n = ds_ff_collect_players_from_queue(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOnlineQueue2Offset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
    } else if (isOfflineTraining) {
        uint64_t tmp[kDSFFMaxPlayers] = {};
        int n = ds_ff_collect_players_from_list(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOfflineStandListOffset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
        n = ds_ff_collect_players_from_queue(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOfflineQueue1Offset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
        n = ds_ff_collect_players_from_queue(
            ds_ff_read_ptr(matchGame + kDSFFTrainingOfflineQueue2Offset), tmp);
        ds_ff_merge_unique_players(dummyPlayers, &dummyCount, tmp, n);
    }
    ds_ff_merge_unique_players(rawPlayers, &rawCount, dummyPlayers, dummyCount);

    // Also collect NetworkAIPawn instances from Match.CNDCNGBEJBA (match + 0x168)
    uint64_t aiPawns[kDSFFMaxPlayers] = {};
    int aiPawnCount = ds_ff_collect_players_from_id_dict(
        ds_ff_read_ptr(match + kDSFFMatchAIPawnsDictOffset), aiPawns);

    bool showBots = ds_ff_esp_show_bots_enabled();
    bool wantSkeleton = wantEsp && ds_ff_esp_skeleton_enabled();
    bool wantWeapon = wantEsp && ds_ff_esp_weapon_enabled();
    float silentFovPt = ds_ff_silent_fov();
    float viewW = g_dsffViewportW.load(std::memory_order_acquire);
    float viewH = g_dsffViewportH.load(std::memory_order_acquire);
    uint64_t bestSilentEntity = 0;
    uint64_t bestSilentCollider = 0;
    DSFFVec3 bestSilentHead = {};
    float bestSilentDistPt = silentFovPt;
    DSFFVec3 localOrigin = hasLocalPos
        ? DSFFVec3{ localPos.x, localPos.y + 1.55f, localPos.z }
        : DSFFVec3{ 0.0f, 0.0f, 0.0f };
    if (ds_ff_valid(localPlayer)) {
        uint64_t localHeadNode = ds_ff_read_ptr(localPlayer + kDSFFPlayerHeadNodeOffset);
        DSFFVec3 localHead = {};
        if (ds_ff_read_transform_node_pos(localHeadNode, &localHead) &&
            ds_ff_vec3_finite(localHead)) {
            localOrigin = localHead;
        }
    }
    DSFFProjectedPlayer next[kDSFFMaxPlayers] = {};
    int nextCount = 0;
    int totalLiveEnemies = 0;

    for (int i = 0; i < rawCount; i++) {
        uint64_t player = rawPlayers[i];
        if (!ds_ff_valid(player) || player == localPlayer) continue;

        bool isTrainingDummy =
            ((dummyCount > 0) && ds_ff_is_in_ptr_list(player, dummyPlayers, dummyCount)) ||
            ds_ff_object_is_typeinfo(player, kDSFFTrainingDummyTypeInfoRva) ||
            ds_ff_object_is_typeinfo(player, kDSFFTrainingStandDummyTypeInfoRva);

        // Skip recycled entities
        if (ds_ff_read_u8(player + kDSFFEntityRecycleOffset, 0) != 0) continue;

        // Skip hidden / zone-changed ghost players (common in Training Ground)
        if (!isTrainingDummy && ds_ff_player_is_hidden_by_vis_mask(player)) continue;

        // Skip teammates via MatchTeam membership (BR Squad/Duo, CS, Custom, etc.)
        if (!isTrainingDummy && teammateCount > 0 &&
            ds_ff_is_in_ptr_list(player, teammatePtrs, teammateCount)) {
            continue;
        }

        // Bot filter
        bool isBot = isTrainingDummy ||
            (ds_ff_read_u8(player + kDSFFPlayerIsClientBotOffset, 0) != 0);
        if (isBot && !isTrainingDummy && !showBots) continue;

        // Read HP / MaxHP / KnockDown / FactionId / TrainingZone / Hide from PRIDataPool
        uint64_t priPool = ds_ff_read_ptr(player + kDSFFEntityPRIDataPoolOffset);
        int32_t hp = 200;
        int32_t maxHp = 200;
        bool hpValid = false;
        bool knocked = false;
        if (ds_ff_valid(priPool)) {
            if (!isTrainingDummy) {
                int32_t hideVal = 0;
                if (ds_ff_read_pri_i32(priPool, kDSFFPriHideIndex, &hideVal) && hideVal != 0) {
                    continue;
                }
                if (localTrainingZone > 0) {
                    int32_t pZone = 0;
                    if (ds_ff_read_pri_i32(priPool, kDSFFPriTrainingZoneIndex, &pZone) &&
                        pZone != localTrainingZone) {
                        continue;
                    }
                }
                if (localFactionId > 0) {
                    int32_t pFaction = -1;
                    if (ds_ff_read_pri_i32(priPool, kDSFFPriFactionIdIndex, &pFaction) &&
                        pFaction == localFactionId) {
                        continue;
                    }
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
        if (!isTrainingDummy && hpValid && hp <= 0) continue;
        if (isTrainingDummy && (!hpValid || hp <= 0)) {
            hp = 200;
            maxHp = 200;
            hpValid = false;
        }
        if (maxHp < hp) maxHp = hp > 0 ? hp : 200;

        // World positions: root (feet), exact named bones (bone_Head, bone_Pelvis, etc.)
        uint64_t rootTransform = ds_ff_read_ptr(player + kDSFFEntityCachedTransformOffset);
        DSFFVec3 rootPos = {};
        bool hasRootPos = ds_ff_read_transform_pos(rootTransform, &rootPos);
        DSFFNamedBones namedBones = {};
        ds_ff_read_named_bones(player, &namedBones);
        DSFFVec3 exactHead = {};
        bool hasHeadPos = ds_ff_read_player_head_pos(player, namedBones, &exactHead);
        if (hasHeadPos && ds_ff_valid(namedBones.nodePtr[DSFFBoneHead])) {
            namedBones.pos[DSFFBoneHead] = exactHead;
            namedBones.hasPos[DSFFBoneHead] = true;
        }
        DSFFVec3 exactHip = {};
        bool hasHipPos = ds_ff_valid(namedBones.nodePtr[DSFFBonePelvis])
            ? ds_ff_read_transform_node_pos(namedBones.nodePtr[DSFFBonePelvis], &exactHip)
            : ds_ff_read_transform_node_pos(ds_ff_read_ptr(player + kDSFFPlayerHipNodeOffset), &exactHip);
        if (hasHipPos && ds_ff_valid(namedBones.nodePtr[DSFFBonePelvis])) {
            namedBones.pos[DSFFBonePelvis] = exactHip;
            namedBones.hasPos[DSFFBonePelvis] = true;
        }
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

        // Count ALL live enemies (360 degrees, including behind camera)
        totalLiveEnemies++;
        if (nextCount >= kDSFFMaxPlayers) continue;

        // Keep box vertically aligned over rootPos (feet) with clamped head height
        // so running/leaning animations never cause box size or X-position jitter.
        float topYWorld = rootPos.y + 1.85f;
        if (hasHeadPos) {
            float dy = exactHead.y - rootPos.y;
            if (dy > 0.65f && dy < 2.15f) {
                topYWorld = rootPos.y + fminf(fmaxf(dy + 0.28f, 1.00f), 2.05f);
            }
        }
        DSFFVec3 boxTopPos = { rootPos.x, topYWorld, rootPos.z };

        // Project top & feet to normalized screen coordinates
        float headU = 0.0f, headV = 0.0f;
        float footU = 0.0f, footV = 0.0f;
        if (!ds_ff_project_world_to_screen(vp, boxTopPos, &headU, &headV)) continue;
        if (!ds_ff_project_world_to_screen(vp, rootPos, &footU, &footV)) continue;

        // Discard wildly off-screen projections
        if (headU < -0.25f || headU > 1.25f || headV < -0.25f || headV > 1.25f) continue;

        if (wantAimOrSilent && !knocked) {
            DSFFVec3 aimHead = hasHeadPos
                ? DSFFVec3{ exactHead.x, exactHead.y + 0.08f, exactHead.z }
                : DSFFVec3{ rootPos.x, rootPos.y + 1.56f, rootPos.z };
            float aimU = 0.0f, aimV = 0.0f;
            if (ds_ff_project_world_to_screen(vp, aimHead, &aimU, &aimV)) {
                float sx = (aimU - 0.5f) * viewW;
                float sy = (aimV - 0.5f) * viewH;
                float fovDistPt = sqrtf(sx * sx + sy * sy);
                if (fovDistPt <= bestSilentDistPt) {
                    uint64_t headCol = ds_ff_read_ptr(player + kDSFFPlayerHeadColliderOffset);
                    if (!ds_ff_valid(headCol)) {
                        headCol = ds_ff_read_ptr(player + kDSFFAttackableLockedColliderOffset);
                    }
                    bestSilentDistPt = fovDistPt;
                    bestSilentEntity = player;
                    bestSilentCollider = headCol;
                    bestSilentHead = aimHead;
                }
            }
        }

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
        dst.hasSkelHead = false;
        dst.boneSegCount = 0;
        dst.weapon[0] = '\0';

        if (wantSkeleton) {
            ds_ff_read_player_skeleton(player, namedBones, vp, rootPos, dst);
        }

        dst.weapon[0] = '\0';
        if (wantWeapon) {
            ds_ff_read_player_weapon(player, priPool, dst.weapon, sizeof(dst.weapon));
        }

        uint64_t namePtr = ds_ff_read_ptr(player + kDSFFPlayerNickNameOffset);
        if (!ds_ff_valid(namePtr)) {
            namePtr = ds_ff_read_ptr(player + kDSFFPlayerOriginalNickNameOffset);
        }
        ds_ff_read_il2cpp_string(namePtr, dst.name, sizeof(dst.name));
        if (dst.name[0] == '\0') {
            snprintf(dst.name, sizeof(dst.name),
                     isTrainingDummy ? "Dummy" : (isBot ? "BOT" : "Enemy"));
        }
    }

    // Project NetworkAIPawn entities (e.g. Training/PVE bots in Match.CNDCNGBEJBA)
    for (int i = 0; i < aiPawnCount; i++) {
        uint64_t pawn = aiPawns[i];
        if (!ds_ff_valid(pawn)) continue;
        if (ds_ff_read_u8(pawn + kDSFFEntityRecycleOffset, 0) != 0) continue;

        uint64_t rootTf = ds_ff_read_ptr(pawn + kDSFFEntityCachedTransformOffset);
        DSFFVec3 rootPos = {};
        bool hasRootPos = ds_ff_read_transform_pos(rootTf, &rootPos);
        uint64_t headNode = ds_ff_read_ptr(pawn + kDSFFAIPawnHeadNodeOffset);
        DSFFVec3 exactHead = {};
        bool hasHeadPos = ds_ff_read_transform_node_pos(headNode, &exactHead);
        if (!hasRootPos) {
            if (hasHeadPos) {
                rootPos = { exactHead.x, exactHead.y - 1.65f, exactHead.z };
                hasRootPos = true;
            }
        }
        if (!hasRootPos) continue;

        totalLiveEnemies++;
        if (nextCount >= kDSFFMaxPlayers) continue;

        float topYWorld = rootPos.y + 1.82f;
        if (hasHeadPos) {
            float dy = exactHead.y - rootPos.y;
            if (dy > 0.65f && dy < 2.15f) {
                topYWorld = rootPos.y + fminf(fmaxf(dy + 0.20f, 0.95f), 2.00f);
            }
        }
        DSFFVec3 boxTopPos = { rootPos.x, topYWorld, rootPos.z };
        float headU = 0.0f, headV = 0.0f, footU = 0.0f, footV = 0.0f;
        if (!ds_ff_project_world_to_screen(vp, boxTopPos, &headU, &headV)) continue;
        if (!ds_ff_project_world_to_screen(vp, rootPos, &footU, &footV)) continue;
        if (headU < -0.25f || headU > 1.25f || headV < -0.25f || headV > 1.25f) continue;

        if (wantAimOrSilent) {
            DSFFVec3 aimHead = hasHeadPos
                ? DSFFVec3{ exactHead.x, exactHead.y + 0.08f, exactHead.z }
                : DSFFVec3{ rootPos.x, rootPos.y + 1.56f, rootPos.z };
            float aimU = 0.0f, aimV = 0.0f;
            if (ds_ff_project_world_to_screen(vp, aimHead, &aimU, &aimV)) {
                float sx = (aimU - 0.5f) * viewW;
                float sy = (aimV - 0.5f) * viewH;
                float fovDistPt = sqrtf(sx * sx + sy * sy);
                if (fovDistPt <= bestSilentDistPt) {
                    uint64_t pawnCol = ds_ff_read_ptr(pawn + kDSFFAIPawnBoxColliderOffset);
                    if (!ds_ff_valid(pawnCol)) {
                        pawnCol = ds_ff_read_ptr(pawn + kDSFFAIPawnCapsuleColliderOffset);
                    }
                    if (!ds_ff_valid(pawnCol)) {
                        pawnCol = ds_ff_read_ptr(pawn + kDSFFAttackableLockedColliderOffset);
                    }
                    bestSilentDistPt = fovDistPt;
                    bestSilentEntity = pawn;
                    bestSilentCollider = pawnCol;
                    bestSilentHead = aimHead;
                }
            }
        }

        float dist = 0.0f;
        if (hasLocalPos) {
            float dx = rootPos.x - localPos.x;
            float dy = rootPos.y - localPos.y;
            float dz = rootPos.z - localPos.z;
            dist = sqrtf(dx * dx + dy * dy + dz * dz);
        }

        DSFFProjectedPlayer &dst = next[nextCount++];
        dst.playerPtr = pawn;
        dst.headU = headU;
        dst.headV = headV;
        dst.footU = footU;
        dst.footV = footV;
        dst.distance = dist;
        dst.hp = 200;
        dst.maxHp = 200;
        dst.hpValid = false;
        dst.knocked = false;
        dst.isBot = true;
        dst.visible = true;
        dst.hasSkelHead = false;
        dst.boneSegCount = 0;
        dst.weapon[0] = '\0';

        uint64_t namePtr = ds_ff_read_ptr(pawn + kDSFFAIPawnNickNameOffset);
        ds_ff_read_il2cpp_string(namePtr, dst.name, sizeof(dst.name));
        if (dst.name[0] == '\0') {
            snprintf(dst.name, sizeof(dst.name), "Dummy");
        }
    }

    bool aimbotFired = false;
    bool silentLocked = false;
    if (ds_ff_valid(localPlayer)) {
        if (wantAimOrSilent && ds_ff_valid(bestSilentEntity)) {
            DSFFVec3 camOrigin = localOrigin;
            uint64_t mainCamTf = ds_ff_read_ptr(localPlayer + kDSFFPlayerMainCamTransformOffset);
            DSFFVec3 camPos = {};
            if (ds_ff_read_transform_pos(mainCamTf, &camPos) && ds_ff_vec3_finite(camPos)) {
                camOrigin = camPos;
            }
            if (wantAimbot) {
                uint64_t localPriForFire = ds_ff_read_ptr(localPlayer + kDSFFEntityPRIDataPoolOffset);
                bool localFiring = ds_ff_is_local_firing(localPlayer, localPriForFire);
                aimbotFired = ds_ff_apply_aimbot(
                    localPlayer, camOrigin, localOrigin, bestSilentHead, localFiring);
            }
            if (wantSilent) {
                silentLocked = ds_ff_apply_silent_aim(
                    localPlayer, camOrigin, localOrigin,
                    bestSilentEntity, bestSilentCollider, bestSilentHead);
            } else {
                ds_ff_clear_silent_aux_flag(localPlayer);
            }
        } else {
            ds_ff_clear_silent_aux_flag(localPlayer);
        }
    }

    int maxSkelSegs = 0;
    for (int i = 0; i < nextCount; i++) {
        if (next[i].boneSegCount > maxSkelSegs) maxSkelSegs = next[i].boneSegCount;
    }
    char mgName[16] = {};
    ds_ff_read_il2cpp_class_name(matchGame, mgName, sizeof(mgName));
    const char *aimTag = wantAimbot ? (aimbotFired ? "FIRE" : "ON") : "OFF";
    const char *silentTag = wantSilent ? (silentLocked ? "LOCK" : "ON") : "OFF";
    ds_ff_set_status("PID:%u %s T:%d B:%d A:%s S:%s",
                     g_dsffPid, mgName[0] ? mgName : "MG",
                     totalLiveEnemies, maxSkelSegs, aimTag, silentTag);

    os_unfair_lock_lock(&g_dsffSnapshotLock);
    g_dsffProjectedPlayerCount = nextCount;
    g_dsffTotalEnemyCount = totalLiveEnemies;
    if (nextCount > 0) {
        memcpy(g_dsffProjectedPlayers, next, sizeof(DSFFProjectedPlayer) * (size_t)nextCount);
    }
    g_dsffPublishedEpoch = g_dsffMatchEpoch;
    os_unfair_lock_unlock(&g_dsffSnapshotLock);
    g_dsffHasSource.store(totalLiveEnemies > 0 || nextCount > 0, std::memory_order_release);
}
