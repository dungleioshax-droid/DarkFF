// DSBridgeESP.inc.mm — shared-page kernel memory reader + Free Fire hosted overlay.
// Included by DSBridge.mm.
//
// Shared infrastructure: vm region cache, shared-page cache via vmmapremotepage,
// read/write helpers. Free Fire reader lives in DSBridgeFreeFire.inc.mm; this
// file owns the hosted ESP overlay, floating menu, and display render loop.

static BOOL ds_debug_user_address(uint64_t address) {
    return address >= 0x100000000ULL && address < 0x8000000000ULL;
}

typedef struct {
    uint64_t start;
    uint64_t end;
    uint64_t entryAddress;
} DSDebugVMRegion;

enum class DSDebugShmemOwner : uint8_t {
    None = 0,
    FreeFire = 1,
};

// Mapper ownership is confined to ds_bridge_queue. Only the epoch is read by
// the display thread, so publications can reject spans from an old target.
static DSDebugShmemOwner g_debugShmemOwner = DSDebugShmemOwner::None;
static pid_t g_debugShmemPid = 0;
static uint64_t g_debugShmemOwnerVmMap = 0;
static std::atomic<uint64_t> g_debugShmemEpoch(1);

static bool ds_debug_shmem_target_matches(DSDebugShmemOwner owner, pid_t pid,
                                          uint64_t vmMap) {
    return owner != DSDebugShmemOwner::None &&
           g_debugShmemOwner == owner && g_debugShmemPid == pid && pid > 0 &&
           g_debugShmemOwnerVmMap == vmMap && vmMap != 0;
}

static uint64_t ds_debug_shmem_epoch(void) {
    return g_debugShmemEpoch.load(std::memory_order_acquire);
}
static std::vector<DSDebugVMRegion> g_debugVMRegions;
static uint64_t g_debugVMRegionsMap = 0;
static pid_t g_debugVMRegionsPid = 0;
static CFAbsoluteTime g_debugVMRegionsBuiltAt = 0;
static CFAbsoluteTime g_debugVMRegionsLastForcedAt = 0;
static uint32_t g_debugVMRegionEntryCount = 0;
// The vector above is swapped in from a background rebuild queue; every access
// goes through this lock. Generation rejects rebuild results that were started
// before a flush/reset (their entries belong to a dead topology).
static os_unfair_lock g_debugVMRegionsLock = OS_UNFAIR_LOCK_INIT;
static uint64_t g_debugVMRegionsGeneration = 0;
static BOOL g_debugVMRegionsRebuildQueued = NO;

static void ds_debug_vm_regions_reset(void) {
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    g_debugVMRegions.clear();
    g_debugVMRegionsMap = 0;
    g_debugVMRegionsPid = 0;
    g_debugVMRegionsBuiltAt = 0;
    g_debugVMRegionsLastForcedAt = 0;
    g_debugVMRegionEntryCount = 0;
    g_debugVMRegionsGeneration++;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);
}

// Walk the target vm_map entry list into a fresh vector. Runs WITHOUT the
// regions lock so a background queue can absorb the multi-millisecond
// kernel-read burst while the ESP reader keeps using the last good index.
// ds_kread* is mutex-serialized per primitive call, so the reader only ever
// waits one call, never the whole walk.
static BOOL ds_debug_vm_regions_walk(uint64_t vmMap,
                                     std::vector<DSDebugVMRegion> *out,
                                     uint32_t *outEntryCount) {
    if (!vmMap || !off_vm_map_hdr || !off_vm_map_header_links_next ||
        !off_vm_map_header_nentries || !off_vm_map_entry_links_next) {
        return NO;
    }
    std::vector<DSDebugVMRegion> regions;
    uint32_t nentries = 0;
    @try {
        uint64_t header = vmMap + off_vm_map_hdr;
        nentries = ds_kread32(header + off_vm_map_header_nentries);
        uint64_t entry = ds_kreadptr(header + off_vm_map_header_links_next);
        // Long-running game sessions can exceed 9,000 entries after loading
        // gameplay assets. Keep enough headroom to cover the active heap.
        uint32_t limit = MIN(nentries, (uint32_t)16384);
        regions.reserve(limit);
        for (uint32_t index = 0; ds_isvalid(entry) && index < limit; index++) {
            uint64_t range[2] = {0, 0};
            ds_kreadbuf(entry + 0x10, range, sizeof(range));
            if (range[1] > range[0] && ds_debug_user_address(range[0]) &&
                ds_debug_user_address(range[1] - 1)) {
                regions.push_back({range[0], range[1], entry});
            }
            uint64_t next = ds_kreadptr(entry + off_vm_map_entry_links_next);
            if (!ds_isvalid(next) || next == entry) break;
            entry = next;
        }
    } @catch (__unused NSException *exception) {
        return NO;
    }
    if (regions.empty()) return NO;
    out->swap(regions);
    if (outEntryCount) *outEntryCount = nentries;
    return YES;
}

// Synchronous build — attach path only (once per target lifetime), where a
// one-time stall is acceptable and the reader has nothing to show yet anyway.
static BOOL ds_debug_vm_regions_rebuild(uint64_t vmMap, pid_t pid, BOOL forced) {
    (void)forced;
    std::vector<DSDebugVMRegion> regions;
    uint32_t nentries = 0;
    if (!ds_debug_vm_regions_walk(vmMap, &regions, &nentries)) return NO;
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    g_debugVMRegions.swap(regions);
    g_debugVMRegionsMap = vmMap;
    g_debugVMRegionsPid = pid;
    g_debugVMRegionsBuiltAt = CFAbsoluteTimeGetCurrent();
    g_debugVMRegionEntryCount = nentries;
    g_debugVMRegionsGeneration++;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);
    return YES;
}

static dispatch_queue_t ds_debug_regions_queue(void) {
    static dispatch_queue_t queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.darkspeed.ff.vmregions",
                                      DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static BOOL ds_pid_alive_userspace(pid_t pid);

// Hot-path policy: NEVER walk the target vm_map on the reader queue. A large
// map walk can freeze the serial reader for tens-to-hundreds of milliseconds
// when the game maps a fresh region mid-match. A miss fails the current read
// and refreshes the index asynchronously here.
static void ds_debug_vm_regions_request_async(uint64_t vmMap, pid_t pid) {
    if (!vmMap || !pid) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    if (g_debugVMRegionsRebuildQueued ||
        now - g_debugVMRegionsLastForcedAt < 1.0) {
        os_unfair_lock_unlock(&g_debugVMRegionsLock);
        return;
    }
    g_debugVMRegionsRebuildQueued = YES;
    g_debugVMRegionsLastForcedAt = now;
    uint64_t generation = g_debugVMRegionsGeneration;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);

    dispatch_async(ds_debug_regions_queue(), ^{
        os_unfair_lock_lock(&g_debugVMRegionsLock);
        BOOL staleBeforeWalk = (generation != g_debugVMRegionsGeneration);
        os_unfair_lock_unlock(&g_debugVMRegionsLock);
        if (staleBeforeWalk || !ds_pid_alive_userspace(pid)) {
            os_unfair_lock_lock(&g_debugVMRegionsLock);
            g_debugVMRegionsRebuildQueued = NO;
            os_unfair_lock_unlock(&g_debugVMRegionsLock);
            return;
        }
        std::vector<DSDebugVMRegion> regions;
        uint32_t nentries = 0;
        BOOL ok = ds_debug_vm_regions_walk(vmMap, &regions, &nentries);
        os_unfair_lock_lock(&g_debugVMRegionsLock);
        g_debugVMRegionsRebuildQueued = NO;
        if (ok && generation == g_debugVMRegionsGeneration) {
            g_debugVMRegions.swap(regions);
            g_debugVMRegionsMap = vmMap;
            g_debugVMRegionsPid = pid;
            g_debugVMRegionsBuiltAt = CFAbsoluteTimeGetCurrent();
            g_debugVMRegionEntryCount = nentries;
            g_debugVMRegionsGeneration++;
        }
        os_unfair_lock_unlock(&g_debugVMRegionsLock);
    });
}

// The vm_map walk preserves address order. Binary search keeps a page miss
// from scanning thousands of regions while holding the shared lock.
static int ds_debug_vm_region_index_locked(uint64_t address, uint64_t endAddress) {
    size_t low = 0;
    size_t high = g_debugVMRegions.size();
    while (low < high) {
        size_t mid = low + (high - low) / 2;
        if (g_debugVMRegions[mid].end <= address) low = mid + 1;
        else high = mid;
    }
    if (low >= g_debugVMRegions.size()) return -1;
    const DSDebugVMRegion &region = g_debugVMRegions[low];
    return address >= region.start && endAddress < region.end ? (int)low : -1;
}

static BOOL ds_debug_vm_regions_contains(uint64_t address, uint64_t endAddress) {
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    BOOL found = ds_debug_vm_region_index_locked(address, endAddress) >= 0;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);
    return found;
}

static uint64_t ds_debug_vm_region_entry(uint64_t address, uint64_t endAddress) {
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    int index = ds_debug_vm_region_index_locked(address, endAddress);
    uint64_t entryAddress = index >= 0 ? g_debugVMRegions[(size_t)index].entryAddress : 0;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);
    return entryAddress;
}

static BOOL ds_debug_address_mapped(uint64_t vmMap, uint64_t address, size_t length) {
    if (!vmMap || length == 0 || !ds_debug_user_address(address)) return NO;
    uint64_t endAddress = address + (uint64_t)length - 1ULL;
    if (endAddress < address || !ds_debug_user_address(endAddress)) return NO;
    if (!off_vm_map_hdr || !off_vm_map_header_links_next ||
        !off_vm_map_header_nentries || !off_vm_map_entry_links_next) {
        return YES;
    }

    // Index lookup only. Any miss (stale target or genuinely new region) defers
    // to a background rebuild and fails this frame — the reader must never eat
    // a vm_map walk mid-match.
    BOOL stale;
    os_unfair_lock_lock(&g_debugVMRegionsLock);
    stale = g_debugVMRegionsMap != vmMap ||
            g_debugVMRegionsPid != g_debugShmemPid;
    os_unfair_lock_unlock(&g_debugVMRegionsLock);
    if (stale) {
        ds_debug_vm_regions_request_async(vmMap, g_debugShmemPid);
        return NO;
    }
    if (ds_debug_vm_regions_contains(address, endAddress)) return YES;
    ds_debug_vm_regions_request_async(vmMap, g_debugShmemPid);
    return NO;
}

static void ds_debug_release_shmem(struct vmshmem shmem) {
    // Intentionally leak everything: deallocating the named entry makes the
    // kernel tear down a vm_map_entry we crafted to point at the target's
    // vm_object. If the target already died, that teardown dereferences a
    // freed object → kernel panic (this was the quit-game panic). The leaked
    // port + pinned object cost a few KB each and vanish on reboot.
    (void)shmem;
}

// Release path for when the target process is VERIFIED alive: the crafted
// vm_map_entry teardown then references a live vm_object, which is exactly
// the normal named-entry teardown path — safe. Use this to keep the pinned
// page/port footprint from growing forever across matches and toggles.
static void ds_debug_release_shmem_live(struct vmshmem shmem) {
    if (shmem.localAddress) {
        mach_vm_deallocate(mach_task_self_, shmem.localAddress, PAGE_SIZE);
    }
    if (shmem.port) {
        mach_port_deallocate(mach_task_self_, (mach_port_t)shmem.port);
    }
}

// Kernel proc address of the cached Free Fire target, set by the attach path.
// Lets the alive check read one word instead of walking the whole allproc
// list (hundreds of KRW round trips) on every flush.
static uint64_t g_debugShmemProc = 0;

// Userspace liveness probe with NO kernel reads. This gate is mandatory
// before any kread of a cached proc address: a cached proc points into the
// proc_task zone, and after the target exits zalloc GC can return the whole
// page to the VM under memory pressure. Reading it then faults inside the
// ICMPv6 copy path -> kernel data abort (panic log: "Zone: proc_task,
// use-after-free"). kill(pid, 0) never dereferences our cached pointer.
static BOOL ds_pid_alive_userspace(pid_t pid) {
    if (pid <= 0) return NO;
    return (kill(pid, 0) == 0 || errno == EPERM) ? YES : NO;
}

// True only when the cached target still resolves to a live proc. The pid
// must be alive in userspace first; only then is one kread of p_pid at the
// cached proc address allowed. A reused slot yields a mismatched pid. Falls
// back to the full walk only when no proc address is cached.
static BOOL ds_debug_target_alive(void) {
    pid_t pid = g_debugShmemPid;
    if (!pid || !ds_is_ready()) return NO;
    if (!ds_pid_alive_userspace(pid)) return NO;
    if (ds_isvalid(g_debugShmemProc) && off_proc_p_pid) {
        return ds_kread32(g_debugShmemProc + off_proc_p_pid) == (uint32_t)pid ? YES : NO;
    }
    uint64_t proc = procbypid(pid);
    return ds_isvalid(proc) ? YES : NO;
}

// Called before any live-release unmap so the reader can drop pins pointing
// into the cache (clears the camera source under its own lock, which is also
// the lock held while memcpy'ing it -> race-free).
static void (*g_debugPreUnmapHook)(void) = NULL;
static void ds_debug_set_pre_unmap_hook(void (*hook)(void)) {
    g_debugPreUnmapHook = hook;
}

// Fl0rkFF-style shared-page cache. vmmapremotepage() performs kernel WRITES
// (vm_object refcount++, crafted zone element) on every call; hundreds of
// those per second while the target mutates its vm_map corrupt kernel zone
// memory and panic the device a few minutes later. Map each page at most once
// per target topology generation; per-tick reads then become plain local
// memcpy. Keep enough mappings for a complete match working set so active
// pages do not churn through repeated evict+remap cycles.
#define DS_DEBUG_SHMEM_SLOTS 2048
static struct {
    uint64_t vmMap;
    uint64_t pageAddress;
    struct vmshmem shmem;
    uint64_t tick;
    uint32_t pinCount;
} g_debugShmemCache[DS_DEBUG_SHMEM_SLOTS];
static uint64_t g_debugShmemTick = 0;
static int g_debugShmemCount = 0;
static std::unordered_map<uint64_t, int> g_debugShmemIndex;

static void ds_debug_shmem_flush_ex(BOOL targetAlive) {
    // Clear every published span even when the dead target's mappings must be
    // leaked. A leaked local address is still the wrong process generation.
    if (g_debugPreUnmapHook) g_debugPreUnmapHook();
    for (int index = 0; index < DS_DEBUG_SHMEM_SLOTS; index++) {
        if (g_debugShmemCache[index].shmem.used) {
            if (targetAlive) {
                ds_debug_release_shmem_live(g_debugShmemCache[index].shmem);
            } else {
                ds_debug_release_shmem(g_debugShmemCache[index].shmem);
            }
        }
        g_debugShmemCache[index].vmMap = 0;
        g_debugShmemCache[index].pageAddress = 0;
        g_debugShmemCache[index].shmem = (struct vmshmem){0};
        g_debugShmemCache[index].tick = 0;
        g_debugShmemCache[index].pinCount = 0;
    }
    g_debugShmemTick = 0;
    g_debugShmemOwner = DSDebugShmemOwner::None;
    g_debugShmemPid = 0;
    g_debugShmemOwnerVmMap = 0;
    g_debugShmemProc = 0;
    g_debugShmemCount = 0;
    g_debugShmemIndex.clear();
    ds_debug_vm_regions_reset();
    g_debugShmemEpoch.fetch_add(1, std::memory_order_acq_rel);
}

// Claiming a different backend/process invalidates every mapping and live span
// from the previous owner. Callers rebuild the VM-region index after a claim.
static bool ds_debug_shmem_claim_target(DSDebugShmemOwner owner, pid_t pid,
                                        uint64_t proc, uint64_t vmMap) {
    if (owner == DSDebugShmemOwner::None || pid <= 0 ||
        !ds_isvalid(proc) || !ds_isvalid(vmMap)) {
        return false;
    }
    if (ds_debug_shmem_target_matches(owner, pid, vmMap)) {
        g_debugShmemProc = proc;
        return true;
    }

    BOOL previousTargetAlive = ds_debug_target_alive();
    ds_debug_shmem_flush_ex(previousTargetAlive);
    g_debugShmemOwner = owner;
    g_debugShmemPid = pid;
    g_debugShmemOwnerVmMap = vmMap;
    g_debugShmemProc = proc;
    return true;
}

static void ds_debug_shmem_release_owner(DSDebugShmemOwner owner,
                                         BOOL targetAlive) {
    if (owner == DSDebugShmemOwner::None || g_debugShmemOwner != owner) return;
    ds_debug_shmem_flush_ex(targetAlive);
}

// UE replaces large parts of its heap while moving between lobby/map worlds.
// The process and vm_map survive, but a user virtual page can now refer to a
// different vm_object. Cached shared mappings are tied to the old object, so
// forget them at a known topology boundary while keeping the current target.
// The target is alive here (same pid, verified this tick), so flush WITH
// release — this is what bounds the pin/leak footprint across matches.
static void ds_debug_shmem_invalidate_target_pages(void) {
    DSDebugShmemOwner targetOwner = g_debugShmemOwner;
    pid_t targetPid = g_debugShmemPid;
    uint64_t targetVmMap = g_debugShmemOwnerVmMap;
    uint64_t targetProc = g_debugShmemProc;
    BOOL alive = ds_debug_target_alive();
    ds_debug_shmem_flush_ex(alive);
    g_debugShmemOwner = targetOwner;
    g_debugShmemPid = targetPid;
    g_debugShmemOwnerVmMap = targetVmMap;
    g_debugShmemProc = targetProc;
}

static uint64_t ds_debug_map_page(uint64_t vmMap, uint64_t pageAddress) {
    if (!ds_isvalid(vmMap) || !ds_debug_user_address(pageAddress)) return 0;
    if (g_debugShmemOwner == DSDebugShmemOwner::None ||
        g_debugShmemOwnerVmMap != vmMap || !g_debugShmemPid) return 0;

    if (g_debugShmemIndex.bucket_count() < DS_DEBUG_SHMEM_SLOTS) {
        g_debugShmemIndex.reserve(DS_DEBUG_SHMEM_SLOTS);
    }
    g_debugShmemTick++;
    auto cached = g_debugShmemIndex.find(pageAddress);
    if (cached != g_debugShmemIndex.end()) {
        int index = cached->second;
        if (index >= 0 && index < g_debugShmemCount &&
            g_debugShmemCache[index].shmem.used &&
            g_debugShmemCache[index].vmMap == vmMap &&
            g_debugShmemCache[index].pageAddress == pageAddress) {
            g_debugShmemCache[index].tick = g_debugShmemTick;
            return g_debugShmemCache[index].shmem.localAddress;
        }
        g_debugShmemIndex.erase(cached);
    }

    // One-time per page: the mapping check plus the vm_object craft. The walk
    // and the kernel writes must not race a dying target — the reader proves
    // the pid at the start of every tick; never map without a live target.
    if (!g_debugShmemPid) return 0;
    if (!ds_debug_address_mapped(vmMap, pageAddress, PAGE_SIZE)) return 0;
    uint64_t entryAddress = ds_debug_vm_region_entry(
        pageAddress, pageAddress + (uint64_t)PAGE_SIZE - 1ULL);
    if (!entryAddress) return 0;

    int slot = -1;
    BOOL appendedSlot = NO;
    if (g_debugShmemCount < DS_DEBUG_SHMEM_SLOTS) {
        slot = g_debugShmemCount++;
        appendedSlot = YES;
    } else {
        uint64_t oldestTick = UINT64_MAX;
        for (int index = 0; index < g_debugShmemCount; index++) {
            if (!g_debugShmemCache[index].shmem.used) {
                slot = index;
                break;
            }
            // Never evict a page with a live display-thread lease.
            if (g_debugShmemCache[index].pinCount != 0) continue;
            if (g_debugShmemCache[index].tick <= oldestTick) {
                oldestTick = g_debugShmemCache[index].tick;
                slot = index;
            }
        }
    }
    if (slot < 0) return 0;

    // Use the entry captured by the region-index pass. Calling the legacy
    // vmmapremotepage() here would walk up to 9,000 kernel entries again for
    // every newly observed pawn/mesh/bone page.
    struct vmshmem shmem = vmmapremotepagefromentry(entryAddress, pageAddress);
    if (!shmem.used || !shmem.localAddress) {
        // The target may have mutated its vm_map after the index was built.
        // Refresh the index in the background rather than re-walking it here
        // on the reader queue; this page maps on a later frame once it lands.
        ds_debug_vm_regions_request_async(vmMap, g_debugShmemPid);
    }
    if (!shmem.used || !shmem.localAddress) {
        if (appendedSlot) g_debugShmemCount--;
        ds_debug_release_shmem(shmem);
        return 0;
    }
    if (g_debugShmemCache[slot].shmem.used) {
        auto indexed = g_debugShmemIndex.find(g_debugShmemCache[slot].pageAddress);
        if (indexed != g_debugShmemIndex.end() && indexed->second == slot) {
            g_debugShmemIndex.erase(indexed);
        }
        // Mid-match churn: the target is alive (attach validated this tick),
        // so actually release the mapping instead of leaking it. Without this,
        // every eviction past 1024 pages pins another vm_object + wired page
        // forever, and the footprint only stops growing at a jetsam/panic.
        ds_debug_release_shmem_live(g_debugShmemCache[slot].shmem);
    }
    g_debugShmemCache[slot].vmMap = vmMap;
    g_debugShmemCache[slot].pageAddress = pageAddress;
    g_debugShmemCache[slot].shmem = shmem;
    g_debugShmemCache[slot].tick = g_debugShmemTick;
    g_debugShmemCache[slot].pinCount = 0;
    g_debugShmemIndex[pageAddress] = slot;
    return shmem.localAddress;
}

// Acquire/release a long-lived page lease for a source published to another
// thread. All calls are bridge-queue confined; a stale-epoch release is a no-op
// because its slot was already cleared by the owner transition.
static uint64_t ds_debug_map_page_pinned(DSDebugShmemOwner owner,
                                         uint64_t vmMap,
                                         uint64_t pageAddress,
                                         uint64_t *epochOut) {
    if (owner == DSDebugShmemOwner::None || g_debugShmemOwner != owner ||
        g_debugShmemOwnerVmMap != vmMap) return 0;
    uint64_t localAddress = ds_debug_map_page(vmMap, pageAddress);
    if (!localAddress) return 0;
    auto cached = g_debugShmemIndex.find(pageAddress);
    if (cached == g_debugShmemIndex.end()) return 0;
    int index = cached->second;
    if (index < 0 || index >= g_debugShmemCount ||
        !g_debugShmemCache[index].shmem.used ||
        g_debugShmemCache[index].vmMap != vmMap ||
        g_debugShmemCache[index].pageAddress != pageAddress ||
        g_debugShmemCache[index].shmem.localAddress != localAddress ||
        g_debugShmemCache[index].pinCount == UINT32_MAX) {
        return 0;
    }
    g_debugShmemCache[index].pinCount++;
    if (epochOut) *epochOut = ds_debug_shmem_epoch();
    return localAddress;
}

static void ds_debug_unpin_page(DSDebugShmemOwner owner, uint64_t vmMap,
                                uint64_t epoch, uint64_t pageAddress) {
    if (owner == DSDebugShmemOwner::None || g_debugShmemOwner != owner ||
        g_debugShmemOwnerVmMap != vmMap ||
        epoch != ds_debug_shmem_epoch()) return;
    auto cached = g_debugShmemIndex.find(pageAddress);
    if (cached == g_debugShmemIndex.end()) return;
    int index = cached->second;
    if (index < 0 || index >= g_debugShmemCount ||
        !g_debugShmemCache[index].shmem.used ||
        g_debugShmemCache[index].vmMap != vmMap ||
        g_debugShmemCache[index].pageAddress != pageAddress ||
        g_debugShmemCache[index].pinCount == 0) return;
    g_debugShmemCache[index].pinCount--;
}

static BOOL ds_debug_read_bytes(uint64_t vmMap, uint64_t address, void *buffer, size_t length) {
    if (!vmMap || !address || !buffer || length == 0) return NO;

    @try {
    uint8_t *dst = (uint8_t *)buffer;
    uint64_t current = address;
    size_t remaining = length;
    const uint64_t pageSize = (uint64_t)PAGE_SIZE;
    const uint64_t pageMask = pageSize - 1ULL;

    while (remaining > 0) {
        if (!ds_debug_user_address(current)) return NO;

        uint64_t pageAddress = current & ~pageMask;
        uint64_t pageOffset = current & pageMask;
        size_t copySize = (size_t)MIN((uint64_t)remaining, pageSize - pageOffset);

        // Cached page mapping: no per-read vm_map walk, no kernel writes.
        uint64_t localPage = ds_debug_map_page(vmMap, pageAddress);
        if (!localPage) return NO;

        memcpy(dst, (const void *)(uintptr_t)(localPage + pageOffset), copySize);

        dst += copySize;
        current += copySize;
        remaining -= copySize;
    }

    return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// Write counterpart of ds_debug_read_bytes. The shared-page mapping is created
// with VM_PROT_ALL, so RW heap pages of the target are writable straight
// through the local alias. Bridge-queue callers only; a read-only or unmapped
// page just fails the copy (or, for a genuinely RO object, must be caught by
// the caller's read-back verify).
static BOOL ds_debug_write_bytes(uint64_t vmMap, uint64_t address, const void *buffer, size_t length) {
    if (!vmMap || !address || !buffer || length == 0) return NO;

    @try {
    const uint8_t *src = (const uint8_t *)buffer;
    uint64_t current = address;
    size_t remaining = length;
    const uint64_t pageSize = (uint64_t)PAGE_SIZE;
    const uint64_t pageMask = pageSize - 1ULL;

    while (remaining > 0) {
        if (!ds_debug_user_address(current)) return NO;

        uint64_t pageAddress = current & ~pageMask;
        uint64_t pageOffset = current & pageMask;
        size_t copySize = (size_t)MIN((uint64_t)remaining, pageSize - pageOffset);

        uint64_t localPage = ds_debug_map_page(vmMap, pageAddress);
        if (!localPage) return NO;

        memcpy((void *)(uintptr_t)(localPage + pageOffset), src, copySize);

        src += copySize;
        current += copySize;
        remaining -= copySize;
    }

    return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

typedef struct {
    uint64_t address;
    void *buffer;
    size_t length;
    BOOL success;
} DSDebugReadRange;

// DarkSword scatter equivalent for the hot mesh/bone path. Resolve every
// target page first, then copy all ranges from the pinned local mappings. This
// keeps page-creation work out of the middle of a logical frame snapshot. The
// Reader ranges are <= one page and therefore span at most two target pages.
static BOOL ds_debug_read_list(uint64_t vmMap, DSDebugReadRange *ranges, size_t count) {
    if (!vmMap || !ranges || count == 0 || count > 128) return NO;
    struct PinnedRange {
        uint64_t first;
        uint64_t second;
        uint64_t firstPage;
        uint64_t secondPage;
        uint64_t epoch;
        size_t firstLength;
        size_t length;
    };
    // The reader batches are capped at 128 ranges. Keep this scratch storage
    // on the stack so the display-rate path never touches the heap allocator.
    PinnedRange pinned[128] = {};
    const uint64_t pageSize = (uint64_t)PAGE_SIZE;
    const uint64_t pageMask = pageSize - 1ULL;
    DSDebugShmemOwner owner = g_debugShmemOwner;
    BOOL allOK = YES;

    for (size_t i = 0; i < count; i++) {
        ranges[i].success = NO;
        uint64_t address = ranges[i].address;
        size_t length = ranges[i].length;
        if (!address || !ranges[i].buffer || length == 0 || length > PAGE_SIZE) {
            allOK = NO;
            continue;
        }
        uint64_t end = address + (uint64_t)length - 1ULL;
        if (end < address || !ds_debug_user_address(address) || !ds_debug_user_address(end)) {
            allOK = NO;
            continue;
        }
        uint64_t firstPage = address & ~pageMask;
        uint64_t lastPage = end & ~pageMask;
        uint64_t mapperEpoch = 0;
        uint64_t firstLocal = ds_debug_map_page_pinned(
            owner, vmMap, firstPage, &mapperEpoch);
        if (!firstLocal) {
            allOK = NO;
            continue;
        }
        size_t firstLength = MIN(length, (size_t)(pageSize - (address & pageMask)));
        uint64_t secondLocal = 0;
        if (lastPage != firstPage) {
            uint64_t secondEpoch = 0;
            secondLocal = ds_debug_map_page_pinned(
                owner, vmMap, lastPage, &secondEpoch);
            if (!secondLocal) {
                ds_debug_unpin_page(owner, vmMap, mapperEpoch, firstPage);
                allOK = NO;
                continue;
            }
            if (secondEpoch != mapperEpoch) {
                ds_debug_unpin_page(owner, vmMap, secondEpoch, lastPage);
                ds_debug_unpin_page(owner, vmMap, mapperEpoch, firstPage);
                allOK = NO;
                continue;
            }
        }
        pinned[i] = {firstLocal + (address & pageMask), secondLocal,
                     firstPage, lastPage != firstPage ? lastPage : 0,
                     mapperEpoch, firstLength, length};
    }

    std::atomic_thread_fence(std::memory_order_acquire);
    for (size_t i = 0; i < count; i++) {
        const PinnedRange &pin = pinned[i];
        if (!pin.first || pin.length == 0) continue;
        memcpy(ranges[i].buffer, (const void *)(uintptr_t)pin.first, pin.firstLength);
        size_t remaining = pin.length - pin.firstLength;
        if (remaining) {
            memcpy((uint8_t *)ranges[i].buffer + pin.firstLength,
                   (const void *)(uintptr_t)pin.second, remaining);
        }
        ranges[i].success = YES;
        ds_debug_unpin_page(owner, vmMap, pin.epoch, pin.firstPage);
        if (pin.secondPage) {
            ds_debug_unpin_page(owner, vmMap, pin.epoch, pin.secondPage);
        }
    }
    return allOK;
}

#pragma mark - Floating Free Fire ESP menu (hosted in SpringBoard)

// Entry points implemented in DSBridgeFreeFire.inc.mm (included after this file).
static bool ds_ff_esp_enabled(void);
static bool ds_ff_esp_box_enabled(void);
static bool ds_ff_esp_line_enabled(void);
static bool ds_ff_esp_health_enabled(void);
static bool ds_ff_esp_name_dist_enabled(void);
static bool ds_ff_esp_show_bots_enabled(void);
static bool ds_ff_esp_skeleton_enabled(void);
static bool ds_ff_esp_weapon_enabled(void);
static bool ds_ff_no_recoil_enabled(void);
static void ds_ff_esp_set_enabled(bool v);
static void ds_ff_esp_set_box(bool v);
static void ds_ff_esp_set_line(bool v);
static void ds_ff_esp_set_health(bool v);
static void ds_ff_esp_set_name_dist(bool v);
static void ds_ff_esp_set_show_bots(bool v);
static void ds_ff_esp_set_skeleton(bool v);
static void ds_ff_esp_set_weapon(bool v);
static void ds_ff_no_recoil_set_enabled(bool v);
static void ds_ff_copy_status(char *outBuf, size_t outCap);

static NSString * const kDSFFEspEnabledKey = @"ff_esp_enabled";
static NSString * const kDSFFEspBoxKey = @"ff_esp_box";
static NSString * const kDSFFEspLineKey = @"ff_esp_line";
static NSString * const kDSFFEspHealthKey = @"ff_esp_health";
static NSString * const kDSFFEspNameDistKey = @"ff_esp_name_dist";
static NSString * const kDSFFEspShowBotsKey = @"ff_esp_show_bots";
static NSString * const kDSFFEspSkeletonKey = @"ff_esp_skeleton";
static NSString * const kDSFFEspWeaponKey = @"ff_esp_weapon";
static NSString * const kDSFFNoRecoilKey = @"ff_no_recoil";
static NSString * const kDSFFMenuAnchorXKey = @"ff_menu_anchor_x";
static NSString * const kDSFFMenuAnchorYKey = @"ff_menu_anchor_y";
static NSString * const kDSFFMenuPanelXKey = @"ff_menu_panel_x";
static NSString * const kDSFFMenuPanelYKey = @"ff_menu_panel_y";
static NSString * const kDSFFStreamerModeKey = @"ff_streamer_mode";
static NSString * const kDSFFMenuThemeKey = @"ff_menu_theme";
static BOOL g_dsStreamerMode = NO;
static const double kDSHostedMenuLevel = 10000020.0;
static const CGFloat kDSHostedMenuButtonSize = 28.0;
static const CGFloat kDSHostedMenuSymbolSize = 13.0;

static void ds_apply_layer_capture_hidden(CALayer *layer, BOOL hideFromCapture) {
    if (!layer) return;
    static SEL setMaskSel = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        setMaskSel = NSSelectorFromString(@"setDisableUpdateMask:");
    });
    if (setMaskSel && [layer respondsToSelector:setMaskSel]) {
        // 0x12 = kCALayerDisableClone (1<<1) | kCALayerDisableCapture (1<<4):
        // keeps overlay visible on the device screen while excluding it from
        // screen recording, ReplayKit, AirPlay, and screenshots.
        uint32_t mask = hideFromCapture ? 0x12u : 0x0u;
        ((void (*)(id, SEL, uint32_t))objc_msgSend)(layer, setMaskSel, mask);
    }
}

static void ds_apply_streamer_mode(BOOL enabled);

// ============================================================================
// DarkFF — Dear ImGui Menu & Floating Toggle (Background-Safe Soft Renderer)
// ============================================================================

@class DSESPMenuViewController;

@interface DSESPMenuWindow : UIWindow
@end

@implementation DSESPMenuWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_ignoresHitTest { return NO; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)keepContextInBackground { return YES; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) return nil;
    SEL acceptSel = NSSelectorFromString(@"dsShouldAcceptHitView:");
    if ([self.rootViewController respondsToSelector:acceptSel]) {
        BOOL accepted = ((BOOL (*)(id, SEL, UIView *))objc_msgSend)(self.rootViewController,
                                                                    acceptSel, hit);
        if (!accepted) return nil;
    }
    return hit;
}
@end

static UIWindow *g_hostedMenuWindow = nil;
static DSESPMenuViewController *g_hostedMenuViewController = nil;
static uint64_t g_hostedMenuRemoteController = 0;
static unsigned g_hostedMenuContextId = 0;
static BOOL g_hostedMenuExpanded = NO;
static int g_hostedMenuLastOrientation = 0;
static CFAbsoluteTime g_hostedMenuLastSetupTryAt = 0;
static CFAbsoluteTime g_hostedMenuLastRegisterTryAt = 0;

static CGRect ds_hosted_menu_frame(void) {
    return UIScreen.mainScreen.bounds;
}

static void ds_hosted_menu_set_expanded(BOOL expanded);

@interface DSImGuiTouchView : UIView
@property (nonatomic, weak) DSESPMenuViewController *owner;
@end

@interface DSESPMenuViewController : UIViewController
- (void)dsSetExpanded:(BOOL)expanded;
- (void)dsApplyOrientation;
- (void)dsRefreshStatus;
- (void)dsDestroyImGui;
- (BOOL)dsShouldAcceptHitView:(UIView *)hitView;
- (void)dsTouchBeganAt:(CGPoint)pt;
- (void)dsTouchMovedAt:(CGPoint)pt;
- (void)dsTouchEndedAt:(CGPoint)pt;
@end

@implementation DSImGuiTouchView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    UITouch *t = touches.anyObject;
    if (t && self.owner) [self.owner dsTouchBeganAt:[t locationInView:self]];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    UITouch *t = touches.anyObject;
    if (t && self.owner) [self.owner dsTouchMovedAt:[t locationInView:self]];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    UITouch *t = touches.anyObject;
    if (t && self.owner) [self.owner dsTouchEndedAt:[t locationInView:self]];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    UITouch *t = touches.anyObject;
    if (t && self.owner) [self.owner dsTouchEndedAt:[t locationInView:self]];
}
@end

@implementation DSESPMenuViewController {
    UIView *_contentView;
    DSImGuiTouchView *_renderView;
    DSImGuiSoftCanvas _imgui;

    BOOL _optEsp;
    BOOL _optBox;
    BOOL _optLine;
    BOOL _optSkeleton;
    BOOL _optHealth;
    BOOL _optNameDist;
    BOOL _optWeapon;
    BOOL _optBots;
    BOOL _optNoRecoil;
    BOOL _optStreamer;
    NSInteger _activeThemeIdx;

    BOOL _panelVisible;
    BOOL _hasAppliedOrientation;
    int _appliedOrientation;
    BOOL _hasButtonAnchor;
    BOOL _hasPanelAnchor;
    CGPoint _buttonAnchorUnit;
    CGPoint _panelAnchorUnit;

    BOOL _draggingToggle;
    BOOL _toggleMoved;
    CGPoint _toggleTouchStartInContent;
    CGPoint _toggleDragStartAnchor;

    BOOL _draggingPanel;
    CGPoint _panelTouchStartInContent;
    CGPoint _panelDragStartAnchor;

    CGRect _toggleRect;
    CGRect _panelRect;
    char _statusText[128];
    double _lastStatusRenderAt;
}

- (void)loadView {
    UIView *root = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    root.backgroundColor = UIColor.clearColor;
    root.opaque = NO;
    self.view = root;

    // _contentView has NO layer.contents and clearColor, so WindowServer passes
    // all touches outside _renderView straight through to the game.
    _contentView = [[UIView alloc] initWithFrame:root.bounds];
    _contentView.backgroundColor = UIColor.clearColor;
    _contentView.opaque = NO;
    [root addSubview:_contentView];

    _renderView = [[DSImGuiTouchView alloc] initWithFrame:CGRectMake(20.0, 58.0, 36.0, 36.0)];
    _renderView.owner = self;
    _renderView.backgroundColor = UIColor.clearColor;
    _renderView.opaque = NO;
    _renderView.multipleTouchEnabled = NO;
    [_contentView addSubview:_renderView];

    strlcpy(_statusText, "External HUD", sizeof(_statusText));
    _imgui.init(2.0f, 14.5f);

    [self dsLoadSettings];
    [self dsApplyThemeStyle:_activeThemeIdx];
    [self dsSyncSettingsToReader];
    [self dsApplyOrientation];
    [self dsLayoutRenderView];
    [self dsRenderMenu];
}

- (BOOL)prefersStatusBarHidden { return YES; }

- (void)dsDestroyImGui {
    _imgui.destroy();
    if (_renderView) {
        _renderView.layer.contents = nil;
    }
}

- (void)dsLoadSettings {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL (^loadBool)(NSString *, BOOL) = ^BOOL(NSString *key, BOOL fallback) {
        id val = [defaults objectForKey:key];
        return val ? [val boolValue] : fallback;
    };
    _optEsp = loadBool(kDSFFEspEnabledKey, YES);
    _optBox = loadBool(kDSFFEspBoxKey, YES);
    _optLine = loadBool(kDSFFEspLineKey, YES);
    _optHealth = loadBool(kDSFFEspHealthKey, YES);
    _optNameDist = loadBool(kDSFFEspNameDistKey, YES);
    _optBots = loadBool(kDSFFEspShowBotsKey, YES);
    _optSkeleton = loadBool(kDSFFEspSkeletonKey, YES);
    _optWeapon = loadBool(kDSFFEspWeaponKey, YES);
    _optNoRecoil = loadBool(kDSFFNoRecoilKey, NO);
    _optStreamer = loadBool(kDSFFStreamerModeKey, NO);

    id storedTheme = [defaults objectForKey:kDSFFMenuThemeKey];
    _activeThemeIdx = storedTheme ? [storedTheme integerValue] : 0;
    if (_activeThemeIdx < 0 || _activeThemeIdx > 5) _activeThemeIdx = 0;

    id storedAnchorX = [defaults objectForKey:kDSFFMenuAnchorXKey];
    id storedAnchorY = [defaults objectForKey:kDSFFMenuAnchorYKey];
    if (storedAnchorX && storedAnchorY) {
        CGFloat x = (CGFloat)[storedAnchorX doubleValue];
        CGFloat y = (CGFloat)[storedAnchorY doubleValue];
        if (isfinite(x) && isfinite(y)) {
            _buttonAnchorUnit = CGPointMake(MIN(MAX(x, 0.04), 0.96), MIN(MAX(y, 0.06), 0.94));
            _hasButtonAnchor = YES;
        }
    }
    id storedPanelX = [defaults objectForKey:kDSFFMenuPanelXKey];
    id storedPanelY = [defaults objectForKey:kDSFFMenuPanelYKey];
    if (storedPanelX && storedPanelY) {
        CGFloat x = (CGFloat)[storedPanelX doubleValue];
        CGFloat y = (CGFloat)[storedPanelY doubleValue];
        if (isfinite(x) && isfinite(y)) {
            _panelAnchorUnit = CGPointMake(MIN(MAX(x, 0.12), 0.88), MIN(MAX(y, 0.12), 0.88));
            _hasPanelAnchor = YES;
        }
    }
}

- (void)dsSyncSettingsToReader {
    ds_ff_esp_set_enabled(_optEsp);
    ds_ff_esp_set_box(_optBox);
    ds_ff_esp_set_line(_optLine);
    ds_ff_esp_set_health(_optHealth);
    ds_ff_esp_set_name_dist(_optNameDist);
    ds_ff_esp_set_show_bots(_optBots);
    ds_ff_esp_set_skeleton(_optSkeleton);
    ds_ff_esp_set_weapon(_optWeapon);
    ds_ff_no_recoil_set_enabled(_optNoRecoil);
    ds_apply_streamer_mode(_optStreamer);

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:_optEsp forKey:kDSFFEspEnabledKey];
    [defaults setBool:_optBox forKey:kDSFFEspBoxKey];
    [defaults setBool:_optLine forKey:kDSFFEspLineKey];
    [defaults setBool:_optHealth forKey:kDSFFEspHealthKey];
    [defaults setBool:_optNameDist forKey:kDSFFEspNameDistKey];
    [defaults setBool:_optBots forKey:kDSFFEspShowBotsKey];
    [defaults setBool:_optSkeleton forKey:kDSFFEspSkeletonKey];
    [defaults setBool:_optWeapon forKey:kDSFFEspWeaponKey];
    [defaults setBool:_optNoRecoil forKey:kDSFFNoRecoilKey];
    [defaults setBool:_optStreamer forKey:kDSFFStreamerModeKey];
    [defaults setInteger:_activeThemeIdx forKey:kDSFFMenuThemeKey];
}

- (ImVec4)dsAccentColorForTheme:(NSInteger)idx {
    switch (idx) {
        case 1: return ImVec4(1.00f, 0.42f, 0.72f, 1.0f); // Sakura
        case 2: return ImVec4(0.05f, 0.86f, 0.66f, 1.0f); // Emerald
        case 3: return ImVec4(1.00f, 0.60f, 0.22f, 1.0f); // Sunset
        case 4: return ImVec4(0.64f, 0.42f, 1.00f, 1.0f); // Violet
        case 5: return ImVec4(0.82f, 0.90f, 1.00f, 1.0f); // Frost
        default: return ImVec4(0.18f, 0.76f, 1.00f, 1.0f); // Crystal
    }
}

- (void)dsApplyThemeStyle:(NSInteger)idx {
    if (!_imgui.ctx) return;
    _activeThemeIdx = (idx >= 0 && idx <= 5) ? idx : 0;
    ImGui::SetCurrentContext(_imgui.ctx);
    ImGuiStyle &s = ImGui::GetStyle();
    ImGui::StyleColorsDark(&s);

    s.WindowRounding = 12.0f;
    s.ChildRounding = 8.0f;
    s.FrameRounding = 6.0f;
    s.PopupRounding = 8.0f;
    s.GrabRounding = 6.0f;
    s.TabRounding = 6.0f;
    s.WindowBorderSize = 1.0f;
    s.FrameBorderSize = 0.0f;
    s.WindowPadding = ImVec2(12.0f, 10.0f);
    s.FramePadding = ImVec2(8.0f, 5.0f);
    s.ItemSpacing = ImVec2(10.0f, 8.0f);

    ImVec4 acc = [self dsAccentColorForTheme:_activeThemeIdx];
    ImVec4 accDim = ImVec4(acc.x, acc.y, acc.z, 0.42f);
    ImVec4 accMid = ImVec4(acc.x, acc.y, acc.z, 0.72f);

    s.Colors[ImGuiCol_WindowBg]         = ImVec4(0.07f, 0.09f, 0.14f, 0.92f);
    s.Colors[ImGuiCol_ChildBg]          = ImVec4(1.00f, 1.00f, 1.00f, 0.05f);
    s.Colors[ImGuiCol_Border]           = ImVec4(acc.x, acc.y, acc.z, 0.50f);
    s.Colors[ImGuiCol_TitleBg]          = ImVec4(0.06f, 0.08f, 0.13f, 0.96f);
    s.Colors[ImGuiCol_TitleBgActive]    = ImVec4(0.09f, 0.12f, 0.20f, 0.98f);
    s.Colors[ImGuiCol_FrameBg]          = ImVec4(1.00f, 1.00f, 1.00f, 0.12f);
    s.Colors[ImGuiCol_FrameBgHovered]   = accDim;
    s.Colors[ImGuiCol_FrameBgActive]    = accMid;
    s.Colors[ImGuiCol_CheckMark]        = acc;
    s.Colors[ImGuiCol_SliderGrab]       = acc;
    s.Colors[ImGuiCol_SliderGrabActive] = acc;
    s.Colors[ImGuiCol_Button]           = accDim;
    s.Colors[ImGuiCol_ButtonHovered]    = accMid;
    s.Colors[ImGuiCol_ButtonActive]     = acc;
    s.Colors[ImGuiCol_Tab]              = ImVec4(1.00f, 1.00f, 1.00f, 0.09f);
    s.Colors[ImGuiCol_TabHovered]       = accMid;
    s.Colors[ImGuiCol_TabSelected]      = acc;
    s.Colors[ImGuiCol_Separator]        = ImVec4(1.00f, 1.00f, 1.00f, 0.16f);
    s.Colors[ImGuiCol_Text]             = ImVec4(0.96f, 0.98f, 1.00f, 1.00f);
}

- (void)dsLayoutRenderView {
    CGFloat bw = CGRectGetWidth(_contentView.bounds);
    CGFloat bh = CGRectGetHeight(_contentView.bounds);
    if (bw < 16.0 || bh < 16.0) return;

    CGFloat sz = 36.0;
    CGFloat half = sz * 0.5;
    CGPoint bAnchor = _hasButtonAnchor
        ? CGPointMake(_buttonAnchorUnit.x * bw, _buttonAnchorUnit.y * bh)
        : CGPointMake(20.0 + half, 58.0 + half);
    bAnchor.x = MIN(MAX(bAnchor.x, half + 6.0), bw - half - 6.0);
    bAnchor.y = MIN(MAX(bAnchor.y, half + 6.0), bh - half - 6.0);
    _buttonAnchorUnit = CGPointMake(bAnchor.x / bw, bAnchor.y / bh);
    _toggleRect = CGRectMake(floor(bAnchor.x - half), floor(bAnchor.y - half), sz, sz);

    CGFloat winW = (bw >= bh) ? MIN((CGFloat)430.0, MAX((CGFloat)320.0, bw - 28.0))
                              : MIN((CGFloat)340.0, MAX((CGFloat)280.0, bw - 20.0));
    CGFloat winH = (bw >= bh) ? MIN((CGFloat)272.0, MAX((CGFloat)230.0, bh - 20.0))
                              : MIN((CGFloat)304.0, MAX((CGFloat)250.0, bh - 40.0));
    CGPoint pAnchor = _hasPanelAnchor
        ? CGPointMake(_panelAnchorUnit.x * bw, _panelAnchorUnit.y * bh)
        : CGPointMake(bw * 0.5, bh * 0.5);
    pAnchor.x = MIN(MAX(pAnchor.x, winW * 0.5 + 8.0), bw - winW * 0.5 - 8.0);
    pAnchor.y = MIN(MAX(pAnchor.y, winH * 0.5 + 8.0), bh - winH * 0.5 - 8.0);
    _panelAnchorUnit = CGPointMake(pAnchor.x / bw, pAnchor.y / bh);
    _panelRect = CGRectMake(floor(pAnchor.x - winW * 0.5), floor(pAnchor.y - winH * 0.5), winW, winH);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _renderView.frame = _panelVisible ? _panelRect : _toggleRect;
    [CATransaction commit];
}

- (void)dsRenderMenu {
    if (!_imgui.ctx || !_renderView) return;
    CGFloat rw = CGRectGetWidth(_renderView.bounds);
    CGFloat rh = CGRectGetHeight(_renderView.bounds);
    if (rw < 8.0 || rh < 8.0) return;

    _imgui.beginFrame((float)rw, (float)rh);

    ImVec4 acc = [self dsAccentColorForTheme:_activeThemeIdx];
    ImU32 accU32 = ImGui::ColorConvertFloat4ToU32(acc);
    bool changed = false;
    bool closedNow = false;

    if (!_panelVisible) {
        ImDrawList *dl = ImGui::GetBackgroundDrawList();
        ImVec2 center((float)rw * 0.5f, (float)rh * 0.5f);
        float radius = fminf((float)rw, (float)rh) * 0.5f - 1.5f;
        dl->AddCircleFilled(center, radius, IM_COL32(14, 18, 28, 225), 28);
        dl->AddCircle(center, radius, accU32, 28, 1.8f);
        const char *tag = "DF";
        ImVec2 ts = ImGui::CalcTextSize(tag);
        dl->AddText(ImVec2(center.x - ts.x * 0.5f, center.y - ts.y * 0.5f),
                    IM_COL32(255, 255, 255, 250), tag);
    } else {
        ImGui::SetNextWindowPos(ImVec2(0.0f, 0.0f), ImGuiCond_Always);
        ImGui::SetNextWindowSize(ImVec2((float)rw, (float)rh), ImGuiCond_Always);

        bool keepOpen = true;
        ImGuiWindowFlags flags = ImGuiWindowFlags_NoCollapse | ImGuiWindowFlags_NoResize |
                                 ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings;
        if (ImGui::Begin("DarkFF  |  ImGui", &keepOpen, flags)) {
            bool attached = (strstr(_statusText, "PID:") != nullptr);
            ImGui::TextColored(attached ? ImVec4(0.25f, 0.94f, 0.65f, 1.0f)
                                        : ImVec4(1.00f, 0.72f, 0.25f, 1.0f),
                               "%s", _statusText[0] ? _statusText : "External HUD");
            ImGui::Separator();

            if (ImGui::BeginTabBar("##DarkFFTabs")) {
                if (ImGui::BeginTabItem("  ESP  ")) {
                    if (ImGui::BeginTable("##EspGrid", 2, ImGuiTableFlags_SizingStretchSame)) {
                        bool v;
                        ImGui::TableNextRow();
                        ImGui::TableSetColumnIndex(0);
                        v = (bool)_optEsp; if (ImGui::Checkbox("Enable ESP", &v)) { _optEsp = v; changed = true; }
                        ImGui::TableSetColumnIndex(1);
                        v = (bool)_optHealth; if (ImGui::Checkbox("Health Bar", &v)) { _optHealth = v; changed = true; }

                        ImGui::TableNextRow();
                        ImGui::TableSetColumnIndex(0);
                        v = (bool)_optBox; if (ImGui::Checkbox("Box ESP", &v)) { _optBox = v; changed = true; }
                        ImGui::TableSetColumnIndex(1);
                        v = (bool)_optNameDist; if (ImGui::Checkbox("Name & Dist", &v)) { _optNameDist = v; changed = true; }

                        ImGui::TableNextRow();
                        ImGui::TableSetColumnIndex(0);
                        v = (bool)_optLine; if (ImGui::Checkbox("Line ESP", &v)) { _optLine = v; changed = true; }
                        ImGui::TableSetColumnIndex(1);
                        v = (bool)_optWeapon; if (ImGui::Checkbox("Weapon ESP", &v)) { _optWeapon = v; changed = true; }

                        ImGui::TableNextRow();
                        ImGui::TableSetColumnIndex(0);
                        v = (bool)_optSkeleton; if (ImGui::Checkbox("Bone ESP", &v)) { _optSkeleton = v; changed = true; }
                        ImGui::TableSetColumnIndex(1);
                        v = (bool)_optBots; if (ImGui::Checkbox("Show Bots", &v)) { _optBots = v; changed = true; }
                        ImGui::EndTable();
                    }
                    ImGui::EndTabItem();
                }

                if (ImGui::BeginTabItem("  Setting  ")) {
                    bool v;
                    v = (bool)_optNoRecoil;
                    if (ImGui::Checkbox("No Recoil", &v)) { _optNoRecoil = v; changed = true; }
                    ImGui::SameLine(180.0f);
                    v = (bool)_optStreamer;
                    if (ImGui::Checkbox("Streamer Mode", &v)) { _optStreamer = v; changed = true; }

                    ImGui::Separator();
                    ImGui::TextDisabled("Menu Theme");
                    static const char * const kThemeNames[6] = {
                        "Crystal", "Sakura", "Emerald", "Sunset", "Violet", "Frost"
                    };
                    float btnW = ((float)rw - 44.0f) / 3.0f;
                    for (int i = 0; i < 6; i++) {
                        if (i > 0 && (i % 3) != 0) ImGui::SameLine();
                        ImVec4 tc = [self dsAccentColorForTheme:i];
                        ImGui::PushStyleColor(ImGuiCol_Button,
                            ImVec4(tc.x, tc.y, tc.z, (i == _activeThemeIdx) ? 0.85f : 0.30f));
                        if (ImGui::Button(kThemeNames[i], ImVec2(btnW, 26.0f))) {
                            [self dsApplyThemeStyle:i];
                            changed = true;
                        }
                        ImGui::PopStyleColor();
                    }

                    ImGui::Spacing();
                    ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.85f, 0.24f, 0.32f, 0.78f));
                    if (ImGui::Button("Reset All Settings", ImVec2(-1.0f, 28.0f))) {
                        _optEsp = YES; _optBox = YES; _optLine = YES; _optSkeleton = YES;
                        _optHealth = YES; _optNameDist = YES; _optWeapon = YES; _optBots = YES;
                        _optNoRecoil = NO; _optStreamer = NO;
                        [self dsApplyThemeStyle:0];
                        changed = true;
                    }
                    ImGui::PopStyleColor();
                    ImGui::EndTabItem();
                }
                ImGui::EndTabBar();
            }
        }
        ImGui::End();

        if (!keepOpen) {
            closedNow = true;
        }
    }

    _imgui.endFrameToLayer(_renderView.layer);

    if (changed) {
        [self dsSyncSettingsToReader];
    }
    if (closedNow) {
        [self dsSetExpanded:NO];
    }
}

- (void)dsTouchBeganAt:(CGPoint)pt {
    if (!_panelVisible) {
        _draggingToggle = YES;
        _toggleMoved = NO;
        _toggleTouchStartInContent = [_contentView convertPoint:pt fromView:_renderView];
        _toggleDragStartAnchor = CGPointMake(CGRectGetMidX(_toggleRect), CGRectGetMidY(_toggleRect));
        return;
    }
    // Drag panel by title bar (excluding top-right close button X).
    CGFloat rw = CGRectGetWidth(_renderView.bounds);
    if (pt.y <= 30.0 && pt.x < rw - 36.0) {
        _draggingPanel = YES;
        _panelTouchStartInContent = [_contentView convertPoint:pt fromView:_renderView];
        _panelDragStartAnchor = CGPointMake(CGRectGetMidX(_panelRect), CGRectGetMidY(_panelRect));
        return;
    }
    if (!_imgui.ctx) return;
    ImGui::SetCurrentContext(_imgui.ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.AddMousePosEvent((float)pt.x, (float)pt.y);
    io.AddMouseButtonEvent(0, true);
    [self dsRenderMenu];
}

- (void)dsTouchMovedAt:(CGPoint)pt {
    if (!_panelVisible) {
        if (!_draggingToggle) return;
        CGPoint cur = [_contentView convertPoint:pt fromView:_renderView];
        CGFloat dx = cur.x - _toggleTouchStartInContent.x;
        CGFloat dy = cur.y - _toggleTouchStartInContent.y;
        if (fabs(dx) > 5.0 || fabs(dy) > 5.0) _toggleMoved = YES;
        CGFloat bw = CGRectGetWidth(_contentView.bounds);
        CGFloat bh = CGRectGetHeight(_contentView.bounds);
        if (bw > 10.0 && bh > 10.0) {
            _buttonAnchorUnit = CGPointMake((_toggleDragStartAnchor.x + dx) / bw,
                                            (_toggleDragStartAnchor.y + dy) / bh);
            _hasButtonAnchor = YES;
            [self dsLayoutRenderView];
        }
        return;
    }
    if (_draggingPanel) {
        CGPoint cur = [_contentView convertPoint:pt fromView:_renderView];
        CGFloat dx = cur.x - _panelTouchStartInContent.x;
        CGFloat dy = cur.y - _panelTouchStartInContent.y;
        CGFloat bw = CGRectGetWidth(_contentView.bounds);
        CGFloat bh = CGRectGetHeight(_contentView.bounds);
        if (bw > 10.0 && bh > 10.0) {
            _panelAnchorUnit = CGPointMake((_panelDragStartAnchor.x + dx) / bw,
                                           (_panelDragStartAnchor.y + dy) / bh);
            _hasPanelAnchor = YES;
            [self dsLayoutRenderView];
        }
        return;
    }
    if (!_imgui.ctx) return;
    ImGui::SetCurrentContext(_imgui.ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.AddMousePosEvent((float)pt.x, (float)pt.y);
    [self dsRenderMenu];
}

- (void)dsTouchEndedAt:(CGPoint)pt {
    if (!_panelVisible) {
        BOOL wasDrag = _draggingToggle;
        BOOL moved = _toggleMoved;
        _draggingToggle = NO;
        _toggleMoved = NO;
        if (wasDrag && !moved) {
            [self dsSetExpanded:YES];
        } else if (wasDrag) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setDouble:_buttonAnchorUnit.x forKey:kDSFFMenuAnchorXKey];
            [defaults setDouble:_buttonAnchorUnit.y forKey:kDSFFMenuAnchorYKey];
        }
        return;
    }
    if (_draggingPanel) {
        _draggingPanel = NO;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setDouble:_panelAnchorUnit.x forKey:kDSFFMenuPanelXKey];
        [defaults setDouble:_panelAnchorUnit.y forKey:kDSFFMenuPanelYKey];
        return;
    }
    if (!_imgui.ctx) return;
    ImGui::SetCurrentContext(_imgui.ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.AddMousePosEvent((float)pt.x, (float)pt.y);
    io.AddMouseButtonEvent(0, false);
    [self dsRenderMenu];
    io.AddMousePosEvent(-FLT_MAX, -FLT_MAX);
    [self dsRenderMenu];
}

- (void)dsSetExpanded:(BOOL)expanded {
    g_hostedMenuExpanded = expanded;
    _panelVisible = expanded;
    _draggingToggle = NO;
    _draggingPanel = NO;
    if (expanded) {
        ds_ff_copy_status(_statusText, sizeof(_statusText));
    }
    [self dsLayoutRenderView];
    [self dsRenderMenu];
}

- (void)dsApplyOrientation {
    if (!_contentView) return;
    CGRect rootBounds = self.view.bounds;
    int orientation = (int)ds_active_orientation();
    if (_hasAppliedOrientation && _appliedOrientation == orientation &&
        CGRectGetWidth(_contentView.bounds) > 0.0) {
        return;
    }
    _hasAppliedOrientation = YES;
    _appliedOrientation = orientation;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)orientation)) {
        _contentView.bounds = CGRectMake(0.0, 0.0, rootBounds.size.height, rootBounds.size.width);
        _contentView.center = CGPointMake(rootBounds.size.width * 0.5, rootBounds.size.height * 0.5);
        double angle = (orientation == UIInterfaceOrientationLandscapeLeft) ? -M_PI_2 : M_PI_2;
        _contentView.transform = CGAffineTransformMakeRotation(angle);
    } else {
        _contentView.bounds = rootBounds;
        _contentView.center = CGPointMake(rootBounds.size.width * 0.5, rootBounds.size.height * 0.5);
        _contentView.transform = CGAffineTransformIdentity;
    }
    [CATransaction commit];
    [self dsLayoutRenderView];
    [self dsRenderMenu];
}

- (void)dsRefreshStatus {
    if (!_panelVisible) return;
    double now = CACurrentMediaTime();
    if (now - _lastStatusRenderAt < 0.25) return;
    _lastStatusRenderAt = now;
    char buf[128] = {};
    ds_ff_copy_status(buf, sizeof(buf));
    if (buf[0] != '\0') {
        strlcpy(_statusText, buf, sizeof(_statusText));
    }
    [self dsRenderMenu];
}

- (BOOL)dsShouldAcceptHitView:(UIView *)hitView {
    return (hitView == _renderView);
}

@end

static void ds_apply_streamer_mode(BOOL enabled) {
    g_dsStreamerMode = enabled;
    void (^apply)(void) = ^{
        ds_apply_layer_capture_hidden(g_hostedWindow.layer, enabled);
        ds_apply_layer_capture_hidden(g_hostedESPView.layer, enabled);
        ds_apply_layer_capture_hidden(g_hostedLayer, enabled);
        ds_apply_layer_capture_hidden(g_hostedMenuWindow.layer, enabled);
        if (g_hostedMenuViewController && g_hostedMenuViewController.isViewLoaded) {
            ds_apply_layer_capture_hidden(g_hostedMenuViewController.view.layer, enabled);
        }
    };
    if (NSThread.isMainThread) {
        apply();
    } else {
        dispatch_async(dispatch_get_main_queue(), apply);
    }
}

static void ds_hosted_menu_set_expanded(BOOL expanded) {
    g_hostedMenuExpanded = expanded;
    if (!g_hostedMenuWindow) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect windowFrame = ds_hosted_menu_frame();
    if (!CGRectEqualToRect(g_hostedMenuWindow.frame, windowFrame))
        g_hostedMenuWindow.frame = windowFrame;
    UIView *rootView = g_hostedMenuWindow.rootViewController.view;
    if (!CGRectEqualToRect(rootView.frame, g_hostedMenuWindow.bounds))
        rootView.frame = g_hostedMenuWindow.bounds;
    [g_hostedMenuViewController dsApplyOrientation];
    [CATransaction commit];
    [g_hostedMenuViewController dsSetExpanded:expanded];
}

static void ds_hosted_menu_register(unsigned contextId) {
    RemoteCall *process = g_springBoard;
    if (!process || !process.trojanMem || !contextId) return;
    if (g_hostedMenuRemoteController) return;
    uint64_t hostClass = ds_remote_class(process, "SBSAccessibilityWindowHostingController");
    if (!hostClass) return;
    uint64_t host = remote_msg(process, hostClass, ds_remote_sel(process, "alloc"), 0, 0, 0, 0);
    if (!host || !ds_remote_invoke_noarg_on_main(process, host, "init")) return;
    uint32_t cid = contextId;
    double level = kDSHostedMenuLevel;
    DSRemoteArgument args[2] = {
        { &cid, sizeof(cid) },
        { &level, sizeof(level) },
    };
    if (ds_remote_invoke_on_main(process, host,
                                 ds_remote_sel(process, "registerWindowWithContextID:atLevel:"),
                                 args, 2)) {
        g_hostedMenuRemoteController = host;
    }
}

static unsigned ds_hosted_menu_setup_on_main(void) {
    if (g_hostedMenuWindow) {
        g_hostedMenuWindow.hidden = NO;
        return g_hostedMenuContextId;
    }

    DSESPMenuWindow *window = [[DSESPMenuWindow alloc] initWithFrame:ds_hosted_menu_frame()];
    window.backgroundColor = UIColor.clearColor;
    window.windowLevel = kDSHostedMenuLevel;
    DSESPMenuViewController *rootVC = [[DSESPMenuViewController alloc] init];
    window.rootViewController = rootVC;
    window.hidden = NO;
    [window makeKeyAndVisible];

    unsigned contextId = ((unsigned (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"_contextId"));
    if (!contextId) {
        window.hidden = YES;
        return 0;
    }

    g_hostedMenuWindow = window;
    g_hostedMenuViewController = rootVC;
    g_hostedMenuContextId = contextId;
    ds_apply_streamer_mode(g_dsStreamerMode);
    ds_hosted_menu_set_expanded(g_hostedMenuExpanded);
    return contextId;
}

static void ds_hosted_menu_ensure(void) {
    if (g_hostedMenuWindow) {
        if (g_hostedMenuContextId && !g_hostedMenuRemoteController) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (now - g_hostedMenuLastRegisterTryAt >= 2.0) {
                g_hostedMenuLastRegisterTryAt = now;
                ds_hosted_menu_register(g_hostedMenuContextId);
            }
        }
        return;
    }

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - g_hostedMenuLastSetupTryAt < 2.0) return;
    g_hostedMenuLastSetupTryAt = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        unsigned contextId = ds_hosted_menu_setup_on_main();
        if (contextId) {
            dispatch_async(ds_bridge_queue(), ^{
                ds_hosted_menu_register(contextId);
            });
        }
    });
}

#pragma mark - Hosted overlay window (registration performed inside SpringBoard)

@interface DSESPHostedWindow : UIWindow
@end

@implementation DSESPHostedWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_ignoresHitTest { return YES; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)keepContextInBackground { return YES; }
@end

@interface DSESPHostedViewController : UIViewController
@end

@implementation DSESPHostedViewController
- (void)loadView {
    self.view = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.view.userInteractionEnabled = NO;
    self.view.opaque = NO;
    self.view.backgroundColor = UIColor.clearColor;
}
- (BOOL)prefersStatusBarHidden { return YES; }
@end

typedef struct {
    uint64_t generation;
    BOOL ffRenderSourceReady;
} DSHostedRenderSnapshot;

static os_unfair_lock g_hostedSnapshotLock = OS_UNFAIR_LOCK_INIT;
static DSHostedRenderSnapshot g_hostedSnapshots[2] = {};
static int g_hostedPublishedSnapshot = -1;
static uint64_t g_hostedSnapshotGeneration = 0;
static uint64_t g_hostedConsumedGeneration = 0;
static BOOL g_hostedFallbackApplyQueued = NO;
static uint64_t g_hostedFallbackToken = 0;
static std::atomic<double> g_hostedLastDisplayLinkTick(0.0);
static std::atomic<uint32_t> g_hostedMaximumFrameRate(60);
static std::atomic<uint64_t> g_hostedDisplayPulse(0);
static uint64_t g_hostedConsumedDisplayPulse = UINT64_MAX;
static std::atomic<bool> g_hostedLayerReady(false);
static CADisplayLink *g_hostedDisplayLink = nil;

// Persistent Free Fire ImGui ESP canvas
static DSImGuiSoftCanvas g_espImGuiCanvas;

static void ds_hosted_consume_render_snapshot(bool fallback,
                                              double timestamp,
                                              double targetTimestamp,
                                              double startedAt);

static void ds_hosted_configure_display_link(CADisplayLink *displayLink) {
    if (!displayLink) return;
    NSInteger maximum = MAX((NSInteger)UIScreen.mainScreen.maximumFramesPerSecond,
                            (NSInteger)30);
    g_hostedMaximumFrameRate.store((uint32_t)maximum,
                                   std::memory_order_release);
    displayLink.preferredFramesPerSecond = maximum;
    if (@available(iOS 15.0, *)) {
        displayLink.preferredFrameRateRange =
            CAFrameRateRangeMake(30.0, (float)maximum, (float)maximum);
    }
}

@interface DSHostedDisplayLinkDriver : NSObject
- (void)displayLinkDidFire:(CADisplayLink *)displayLink;
@end

@implementation DSHostedDisplayLinkDriver
- (void)displayLinkDidFire:(CADisplayLink *)displayLink {
    double startedAt = CACurrentMediaTime();
    g_hostedDisplayPulse.fetch_add(1, std::memory_order_release);
    g_hostedLastDisplayLinkTick.store(startedAt, std::memory_order_relaxed);
    ds_hosted_consume_render_snapshot(false, displayLink.timestamp,
                                      displayLink.targetTimestamp, startedAt);
    g_hostedLastDisplayLinkTick.store(CACurrentMediaTime(),
                                      std::memory_order_relaxed);
}
@end

static DSHostedDisplayLinkDriver *g_hostedDisplayLinkDriver = nil;

static void ds_hosted_apply_orientation(UIInterfaceOrientation orientation) {
    if (!g_hostedLayer || (int)orientation == g_hostedLastOrientation) return;
    g_hostedLastOrientation = (int)orientation;
    CGRect windowBounds = g_hostedWindow.bounds;
    if (UIInterfaceOrientationIsLandscape(orientation)) {
        g_hostedLayer.bounds = CGRectMake(0, 0, windowBounds.size.height,
                                          windowBounds.size.width);
        g_hostedLayer.position = CGPointMake(windowBounds.size.width * 0.5,
                                             windowBounds.size.height * 0.5);
        double angle = orientation == UIInterfaceOrientationLandscapeLeft
            ? -M_PI_2 : M_PI_2;
        g_hostedLayer.affineTransform = CGAffineTransformMakeRotation(angle);
    } else {
        g_hostedLayer.bounds = windowBounds;
        g_hostedLayer.position = CGPointMake(windowBounds.size.width * 0.5,
                                             windowBounds.size.height * 0.5);
        g_hostedLayer.affineTransform = CGAffineTransformIdentity;
    }
    if (g_hostedMenuViewController &&
        (int)orientation != g_hostedMenuLastOrientation) {
        g_hostedMenuLastOrientation = (int)orientation;
        [g_hostedMenuViewController dsApplyOrientation];
    }
}

#pragma mark - Free Fire ESP render (Dear ImGui)

static void ds_hosted_ff_hide_all(void) {
    if (g_hostedLayer && g_hostedLayer.contents != nil) {
        g_hostedLayer.contents = nil;
    }
}

static inline void ds_imgui_text_shadow(ImDrawList *dl, ImVec2 pos, ImU32 col, const char *text) {
    if (!dl || !text || !text[0]) return;
    dl->AddText(ImVec2(pos.x + 1.0f, pos.y + 1.0f), IM_COL32(0, 0, 0, 210), text);
    dl->AddText(pos, col, text);
}

static void ds_hosted_apply_ff(void) {
    if (!g_hostedLayer) return;
    UIInterfaceOrientation orientation = ds_active_orientation();
    if (!UIInterfaceOrientationIsLandscape(orientation)) {
        ds_hosted_ff_hide_all();
        return;
    }

    const CGFloat width = CGRectGetWidth(g_hostedLayer.bounds);
    const CGFloat height = CGRectGetHeight(g_hostedLayer.bounds);
    if (width <= 0.0 || height <= 0.0) {
        ds_hosted_ff_hide_all();
        return;
    }

    if (!ds_ff_esp_enabled()) {
        ds_hosted_ff_hide_all();
        return;
    }

    DSFFProjectedPlayer players[kDSFFMaxPlayers] = {};
    uint64_t epoch = 0;
    int totalEnemyCount = 0;
    int count = ds_ff_copy_projected_players(players, &epoch, &totalEnemyCount);
    if (count <= 0 && totalEnemyCount <= 0) {
        ds_hosted_ff_hide_all();
        return;
    }
    if (count < 0) count = 0;
    if (count > kDSFFMaxPlayers) count = kDSFFMaxPlayers;

    if (!g_espImGuiCanvas.ctx && !g_espImGuiCanvas.init(1.5f, 12.0f)) {
        return;
    }
    g_espImGuiCanvas.beginFrame((float)width, (float)height);
    ImDrawList *dl = ImGui::GetBackgroundDrawList();

    bool drawBox = ds_ff_esp_box_enabled();
    bool drawSkeleton = ds_ff_esp_skeleton_enabled();
    bool drawWeapon = ds_ff_esp_weapon_enabled();
    bool drawLine = ds_ff_esp_line_enabled();
    bool drawHealth = ds_ff_esp_health_enabled();
    bool drawNameDist = ds_ff_esp_name_dist_enabled();

    auto addCornerBox = [&](float x1, float y1, float x2, float y2, ImU32 col, float thick) {
        float cw = fminf((x2 - x1) * 0.28f, 16.0f);
        float ch = fminf((y2 - y1) * 0.22f, 16.0f);
        if (cw < 3.0f) cw = 3.0f;
        if (ch < 3.0f) ch = 3.0f;
        dl->AddLine(ImVec2(x1, y1 + ch), ImVec2(x1, y1), col, thick);
        dl->AddLine(ImVec2(x1, y1), ImVec2(x1 + cw, y1), col, thick);
        dl->AddLine(ImVec2(x2 - cw, y1), ImVec2(x2, y1), col, thick);
        dl->AddLine(ImVec2(x2, y1), ImVec2(x2, y1 + ch), col, thick);
        dl->AddLine(ImVec2(x1, y2 - ch), ImVec2(x1, y2), col, thick);
        dl->AddLine(ImVec2(x1, y2), ImVec2(x1 + cw, y2), col, thick);
        dl->AddLine(ImVec2(x2 - cw, y2), ImVec2(x2, y2), col, thick);
        dl->AddLine(ImVec2(x2, y2), ImVec2(x2, y2 - ch), col, thick);
    };

    int visibleCount = 0;
    for (int i = 0; i < count; i++) {
        const DSFFProjectedPlayer &p = players[i];
        if (!p.visible) continue;

        float headX = p.headU * (float)width;
        float headY = p.headV * (float)height;
        float footX = p.footU * (float)width;
        float footY = p.footV * (float)height;

        float boxH = fabsf(footY - headY);
        if (boxH < 12.0f) boxH = 12.0f;
        if (boxH > (float)height * 0.95f) boxH = (float)height * 0.95f;
        float boxW = boxH * 0.52f;
        float centerX = (headX + footX) * 0.5f;
        float topY = fminf(headY, footY);
        float bottomY = topY + boxH;
        float leftX = centerX - boxW * 0.5f;
        float rightX = centerX + boxW * 0.5f;

        visibleCount++;

        if (drawBox) {
            ImU32 boxCol = p.knocked ? IM_COL32(255, 149, 0, 255)
                         : (p.isBot ? IM_COL32(0, 235, 255, 255)
                                    : IM_COL32(255, 46, 46, 255));
            addCornerBox(leftX, topY, rightX, bottomY, boxCol, p.isBot ? 1.3f : 1.5f);
        }

        if (drawSkeleton && (p.boneSegCount > 0 || p.hasSkelHead)) {
            ImU32 skelCol = p.knocked ? IM_COL32(255, 230, 26, 255) : IM_COL32(255, 255, 255, 242);
            int segs = (p.boneSegCount < kDSFFMaxBoneSegments) ? p.boneSegCount : kDSFFMaxBoneSegments;
            for (int s = 0; s < segs; s++) {
                const DSFFBoneSeg &seg = p.boneSegs[s];
                dl->AddLine(ImVec2(seg.u1 * (float)width, seg.v1 * (float)height),
                            ImVec2(seg.u2 * (float)width, seg.v2 * (float)height),
                            skelCol, 1.3f);
            }
            if (p.hasSkelHead) {
                float hx = p.skelHeadU * (float)width;
                float hy = p.skelHeadV * (float)height;
                float hr = fminf(fmaxf(p.skelHeadR * (float)height, 2.5f), 18.0f);
                dl->AddCircle(ImVec2(hx, hy), hr, skelCol, 14, 1.3f);
            }
        }

        if (drawLine) {
            dl->AddLine(ImVec2((float)width * 0.5f, 0.0f),
                        ImVec2(centerX, topY),
                        IM_COL32(255, 255, 255, 165), 1.0f);
        }

        if (drawHealth && p.hpValid) {
            float maxHp = (p.maxHp > 0) ? (float)p.maxHp : 200.0f;
            float ratio = fminf(fmaxf((float)p.hp / maxHp, 0.0f), 1.0f);
            float barW = 3.0f;
            float barX = leftX - barW - 3.0f;
            dl->AddRectFilled(ImVec2(barX, topY), ImVec2(barX + barW, bottomY), IM_COL32(0, 0, 0, 170));
            if (ratio > 0.0f) {
                float fillH = boxH * ratio;
                ImU32 hpCol = (ratio > 0.6f) ? IM_COL32(38, 230, 76, 255)
                            : ((ratio > 0.3f) ? IM_COL32(255, 204, 26, 255)
                                              : IM_COL32(255, 51, 51, 255));
                dl->AddRectFilled(ImVec2(barX, bottomY - fillH), ImVec2(barX + barW, bottomY), hpCol);
            }
        }

        if (drawNameDist) {
            char lineBuf[128] = {};
            const char *nm = p.name[0] ? p.name : (p.isBot ? "BOT" : "Enemy");
            snprintf(lineBuf, sizeof(lineBuf), "%s [%.0fm]", nm, p.distance);
            ImVec2 ts = ImGui::CalcTextSize(lineBuf);
            ImU32 txtCol = p.knocked ? IM_COL32(255, 196, 64, 255)
                         : (p.isBot ? IM_COL32(128, 245, 255, 255)
                                    : IM_COL32(255, 255, 255, 255));
            ds_imgui_text_shadow(dl, ImVec2(centerX - ts.x * 0.5f, topY - ts.y - 3.0f), txtCol, lineBuf);
        }

        if (drawWeapon && p.weapon[0] != '\0') {
            ImVec2 ts = ImGui::CalcTextSize(p.weapon);
            ds_imgui_text_shadow(dl, ImVec2(centerX - ts.x * 0.5f, bottomY + 2.0f),
                                 IM_COL32(255, 224, 110, 255), p.weapon);
        }
    }

    int displayCount = (totalEnemyCount > visibleCount) ? totalEnemyCount : visibleCount;
    if (displayCount > 0) {
        char cntBuf[32] = {};
        snprintf(cntBuf, sizeof(cntBuf), "%d", displayCount);
        ImVec2 ts = ImGui::CalcTextSize(cntBuf);
        float pillW = fmaxf(44.0f, ts.x + 20.0f);
        float pillH = 22.0f;
        float px = (float)width * 0.5f - pillW * 0.5f;
        float py = 8.0f;
        dl->AddRectFilled(ImVec2(px, py), ImVec2(px + pillW, py + pillH), IM_COL32(0, 0, 0, 150), 6.0f);
        dl->AddText(ImVec2(px + (pillW - ts.x) * 0.5f, py + (pillH - ts.y) * 0.5f),
                    IM_COL32(255, 64, 64, 255), cntBuf);
    }

    g_espImGuiCanvas.endFrameToLayer(g_hostedLayer);
}

static void ds_hosted_consume_render_snapshot(bool fallback,
                                              double timestamp,
                                              double targetTimestamp,
                                              double startedAt) {
    (void)fallback;
    (void)timestamp;
    (void)targetTimestamp;
    (void)startedAt;
    if (!NSThread.isMainThread || !g_hostedLayer) return;
    DSHostedRenderSnapshot snapshot = {};
    BOOL shouldRender = NO;
    os_unfair_lock_lock(&g_hostedSnapshotLock);
    if (g_hostedPublishedSnapshot >= 0) {
        snapshot = g_hostedSnapshots[g_hostedPublishedSnapshot];
    }
    if (snapshot.generation &&
        snapshot.generation != g_hostedConsumedGeneration) {
        g_hostedConsumedGeneration = snapshot.generation;
        shouldRender = YES;
    }
    os_unfair_lock_unlock(&g_hostedSnapshotLock);
    if (!shouldRender) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ds_hosted_apply_orientation(ds_active_orientation());
    ds_hosted_apply_ff();
    if (g_hostedMenuExpanded && g_hostedMenuViewController) {
        [g_hostedMenuViewController dsRefreshStatus];
    }
    [CATransaction commit];
}

static void ds_hosted_publish_render_snapshot(const DSHostedRenderSnapshot &next) {
    BOOL queueFallback = NO;
    uint64_t fallbackToken = 0;
    double now = CACurrentMediaTime();
    os_unfair_lock_lock(&g_hostedSnapshotLock);
    int writeIndex = g_hostedPublishedSnapshot == 0 ? 1 : 0;
    g_hostedSnapshots[writeIndex] = next;
    g_hostedSnapshots[writeIndex].generation = ++g_hostedSnapshotGeneration;
    g_hostedPublishedSnapshot = writeIndex;
    if (now - g_hostedLastDisplayLinkTick.load(std::memory_order_relaxed) > 0.10 &&
        !g_hostedFallbackApplyQueued) {
        g_hostedFallbackApplyQueued = YES;
        fallbackToken = ++g_hostedFallbackToken;
        queueFallback = YES;
    }
    os_unfair_lock_unlock(&g_hostedSnapshotLock);
    if (queueFallback) {
        dispatch_async(dispatch_get_main_queue(), ^{
            double startedAt = CACurrentMediaTime();
            os_unfair_lock_lock(&g_hostedSnapshotLock);
            BOOL validToken = g_hostedFallbackApplyQueued &&
                              fallbackToken == g_hostedFallbackToken;
            BOOL displayLinkResumed =
                g_hostedLastDisplayLinkTick.load(std::memory_order_relaxed) > now;
            os_unfair_lock_unlock(&g_hostedSnapshotLock);
            if (validToken && !displayLinkResumed) {
                ds_hosted_consume_render_snapshot(true, 0.0, 0.0, startedAt);
            }
            os_unfair_lock_lock(&g_hostedSnapshotLock);
            if (fallbackToken == g_hostedFallbackToken) {
                g_hostedFallbackApplyQueued = NO;
            }
            os_unfair_lock_unlock(&g_hostedSnapshotLock);
        });
    }
}

static void ds_hosted_overlay_register(unsigned contextId) {
    RemoteCall *process = g_springBoard;
    if (!process || !process.trojanMem || !contextId) return;
    if (g_hostedRemoteController) return;
    uint64_t hostClass = ds_remote_class(process, "SBSAccessibilityWindowHostingController");
    if (!hostClass) return;
    uint64_t host = remote_msg(process, hostClass, ds_remote_sel(process, "alloc"), 0, 0, 0, 0);
    if (!host || !ds_remote_invoke_noarg_on_main(process, host, "init")) return;
    uint32_t cid = contextId;
    double level = 10000010.0;
    DSRemoteArgument args[2] = {
        { &cid, sizeof(cid) },
        { &level, sizeof(level) },
    };
    if (ds_remote_invoke_on_main(process, host,
                                 ds_remote_sel(process, "registerWindowWithContextID:atLevel:"),
                                 args, 2)) {
        g_hostedRemoteController = host;
        g_hostedSBPid = (pid_t)process.pid;
    }
}

static void ds_hosted_overlay_start_display_link(void) {
    if (g_hostedDisplayLink) return;
    g_hostedDisplayLinkDriver = [[DSHostedDisplayLinkDriver alloc] init];
    g_hostedDisplayLink = [CADisplayLink displayLinkWithTarget:g_hostedDisplayLinkDriver
                                                      selector:@selector(displayLinkDidFire:)];
    ds_hosted_configure_display_link(g_hostedDisplayLink);
    [g_hostedDisplayLink addToRunLoop:NSRunLoop.mainRunLoop
                              forMode:NSRunLoopCommonModes];
}

static unsigned ds_hosted_overlay_setup_on_main(void) {
    if (g_hostedLayer) {
        g_hostedWindow.hidden = NO;
        g_hostedLayerReady.store(true, std::memory_order_release);
        ds_hosted_overlay_start_display_link();
        return g_hostedContextId;
    }
    g_hostedSetupAttempts++;

    CGRect sceneBounds = UIScreen.mainScreen.bounds;
    CGRect content = sceneBounds;
    if (CGRectGetWidth(content) < CGRectGetHeight(content)) {
        content = CGRectMake(0, 0, CGRectGetHeight(content), CGRectGetWidth(content));
    }
    g_hostedContentBounds = content;

    DSESPHostedWindow *window = [[DSESPHostedWindow alloc] initWithFrame:sceneBounds];
    window.backgroundColor = UIColor.clearColor;
    window.windowLevel = 10000010.0;
    DSESPHostedViewController *rootVC = [[DSESPHostedViewController alloc] init];
    window.rootViewController = rootVC;
    UIView *espView = [[UIView alloc] initWithFrame:content];
    espView.userInteractionEnabled = NO;
    espView.opaque = NO;
    espView.clipsToBounds = YES;
    espView.backgroundColor = UIColor.clearColor;
    [rootVC.view addSubview:espView];
    window.hidden = NO;
    [window makeKeyAndVisible];

    unsigned contextId = ((unsigned (*)(id, SEL))objc_msgSend)(window, NSSelectorFromString(@"_contextId"));
    if (!contextId) {
        window.hidden = YES;
        return 0;
    }

    g_hostedWindow = window;
    g_hostedESPView = espView;
    g_hostedLayer = espView.layer;
    g_hostedLayer.contents = nil;
    ds_apply_streamer_mode(g_dsStreamerMode);
    g_espImGuiCanvas.init(1.5f, 12.0f);

    g_hostedLayerReady.store(true, std::memory_order_release);
    ds_hosted_overlay_start_display_link();
    g_hostedContextId = contextId;
    g_hostedLastOrientation = 0;
    return contextId;
}

static void ds_hosted_overlay_frame(void) {
    ds_hosted_menu_ensure();
    if (!g_hostedLayerReady.load(std::memory_order_acquire)) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - g_hostedLastSetupTryAt >= 2.0) {
            g_hostedLastSetupTryAt = now;
            dispatch_async(dispatch_get_main_queue(), ^{
                unsigned contextId = ds_hosted_overlay_setup_on_main();
                if (contextId) {
                    dispatch_async(ds_bridge_queue(), ^{
                        ds_hosted_overlay_register(contextId);
                    });
                }
            });
        }
        return;
    }

    DSHostedRenderSnapshot snapshot = {};

    ds_ff_tick();
    snapshot.ffRenderSourceReady = ds_ff_has_render_source();

    g_hostedPushedFrames++;
    ds_hosted_publish_render_snapshot(snapshot);
}

static void ds_hosted_overlay_start(void) {
    if (g_hostedTimer) return;
    g_hostedLastSetupTryAt = 0;
    os_unfair_lock_lock(&g_hostedSnapshotLock);
    g_hostedPublishedSnapshot = -1;
    g_hostedSnapshotGeneration = 0;
    g_hostedConsumedGeneration = 0;
    g_hostedFallbackApplyQueued = NO;
    ++g_hostedFallbackToken;
    os_unfair_lock_unlock(&g_hostedSnapshotLock);
    g_hostedLastDisplayLinkTick.store(0.0, std::memory_order_relaxed);
    g_hostedDisplayPulse.store(0, std::memory_order_release);
    g_hostedConsumedDisplayPulse = UINT64_MAX;
    ds_ff_overlay_reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        unsigned contextId = ds_hosted_overlay_setup_on_main();
        unsigned menuContextId = ds_hosted_menu_setup_on_main();
        if (contextId || menuContextId) {
            dispatch_async(ds_bridge_queue(), ^{
                if (contextId) ds_hosted_overlay_register(contextId);
                if (menuContextId) ds_hosted_menu_register(menuContextId);
                if (g_hostedTimer) {
                    uint32_t maximumFrameRate = MAX(
                        g_hostedMaximumFrameRate.load(std::memory_order_acquire),
                        30u);
                    dispatch_source_set_timer(
                        g_hostedTimer, DISPATCH_TIME_NOW,
                        (uint64_t)(NSEC_PER_SEC / maximumFrameRate),
                        1 * NSEC_PER_MSEC);
                }
            });
        }
    });
    g_hostedTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                           ds_bridge_queue());
    uint32_t maximumFrameRate = MAX(
        g_hostedMaximumFrameRate.load(std::memory_order_acquire), 30u);
    dispatch_source_set_timer(g_hostedTimer, DISPATCH_TIME_NOW,
                              (uint64_t)(NSEC_PER_SEC / maximumFrameRate),
                              1 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(g_hostedTimer, ^{
        if (g_hostedLayerReady.load(std::memory_order_acquire)) {
            double now = CACurrentMediaTime();
            double lastLink = g_hostedLastDisplayLinkTick.load(std::memory_order_relaxed);
            if (lastLink > 0.0 && (now - lastLink) < 0.05) {
                uint64_t pulse = g_hostedDisplayPulse.load(std::memory_order_acquire);
                if (pulse == g_hostedConsumedDisplayPulse) return;
                g_hostedConsumedDisplayPulse = pulse;
            }
        }
        ds_hosted_overlay_frame();
    });
    dispatch_resume(g_hostedTimer);
}

static void ds_hosted_overlay_pause(void) {
    if (g_hostedTimer) {
        dispatch_source_cancel(g_hostedTimer);
        g_hostedTimer = nil;
    }
    os_unfair_lock_lock(&g_hostedSnapshotLock);
    g_hostedSnapshots[0] = {};
    g_hostedSnapshots[1] = {};
    g_hostedPublishedSnapshot = -1;
    g_hostedSnapshotGeneration = 0;
    g_hostedConsumedGeneration = 0;
    g_hostedFallbackApplyQueued = NO;
    ++g_hostedFallbackToken;
    os_unfair_lock_unlock(&g_hostedSnapshotLock);
    g_hostedLastDisplayLinkTick.store(0.0, std::memory_order_relaxed);
    g_hostedDisplayPulse.store(0, std::memory_order_release);
    g_hostedConsumedDisplayPulse = UINT64_MAX;
    ds_ff_overlay_reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_hostedDisplayLink invalidate];
        g_hostedDisplayLink = nil;
        g_hostedDisplayLinkDriver = nil;
        ds_hosted_menu_set_expanded(NO);
        g_hostedMenuWindow.hidden = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        ds_hosted_ff_hide_all();
        [CATransaction commit];
    });
}

static void ds_hosted_overlay_stop(void) {
    if (g_hostedTimer) {
        dispatch_source_cancel(g_hostedTimer);
        g_hostedTimer = nil;
    }
    g_hostedRemoteController = 0;
    g_hostedMenuRemoteController = 0;
    g_hostedMenuLastSetupTryAt = 0;
    g_hostedMenuLastRegisterTryAt = 0;
    g_hostedMenuLastOrientation = 0;
    g_hostedSBPid = 0;
    g_hostedLayerReady.store(false, std::memory_order_release);
    os_unfair_lock_lock(&g_hostedSnapshotLock);
    g_hostedSnapshots[0] = {};
    g_hostedSnapshots[1] = {};
    g_hostedPublishedSnapshot = -1;
    g_hostedSnapshotGeneration = 0;
    g_hostedConsumedGeneration = 0;
    g_hostedFallbackApplyQueued = NO;
    ++g_hostedFallbackToken;
    os_unfair_lock_unlock(&g_hostedSnapshotLock);
    g_hostedLastDisplayLinkTick.store(0.0, std::memory_order_relaxed);
    g_hostedDisplayPulse.store(0, std::memory_order_release);
    g_hostedConsumedDisplayPulse = UINT64_MAX;
    ds_ff_overlay_reset();
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_hostedDisplayLink invalidate];
        g_hostedDisplayLink = nil;
        g_hostedDisplayLinkDriver = nil;
        g_hostedWindow.hidden = YES;
        g_hostedWindow = nil;
        g_hostedESPView = nil;
        g_hostedLayer = nil;
        [g_hostedMenuViewController dsDestroyImGui];
        g_espImGuiCanvas.destroy();
        g_hostedMenuWindow.hidden = YES;
        g_hostedMenuWindow = nil;
        g_hostedMenuViewController = nil;
        g_hostedMenuContextId = 0;
        g_hostedMenuExpanded = NO;
        g_hostedContentBounds = CGRectNull;
    });
}
