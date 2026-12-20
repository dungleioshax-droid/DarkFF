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
static bool ds_ff_aimbot_enabled(void);
static int ds_ff_head_rate(void);
static bool ds_ff_silent_show_fov_enabled(void);
static float ds_ff_silent_fov(void);
static float ds_ff_aim_speed(void);
static void ds_ff_esp_set_enabled(bool v);
static void ds_ff_esp_set_box(bool v);
static void ds_ff_esp_set_line(bool v);
static void ds_ff_esp_set_health(bool v);
static void ds_ff_esp_set_name_dist(bool v);
static void ds_ff_esp_set_show_bots(bool v);
static void ds_ff_esp_set_skeleton(bool v);
static void ds_ff_esp_set_weapon(bool v);
static void ds_ff_aimbot_set_enabled(bool v);
static void ds_ff_head_rate_set(int percent);
static void ds_ff_silent_show_fov_set_enabled(bool v);
static void ds_ff_silent_set_fov(float radiusPt);
static void ds_ff_aim_speed_set(float speed);
static void ds_ff_set_viewport_size(float width, float height);
static void ds_ff_copy_status(char *outBuf, size_t outCap);

static NSString * const kDSFFEspEnabledKey = @"ff_esp_enabled";
static NSString * const kDSFFEspBoxKey = @"ff_esp_box";
static NSString * const kDSFFEspLineKey = @"ff_esp_line";
static NSString * const kDSFFEspHealthKey = @"ff_esp_health";
static NSString * const kDSFFEspNameDistKey = @"ff_esp_name_dist";
static NSString * const kDSFFEspShowBotsKey = @"ff_esp_show_bots";
static NSString * const kDSFFEspSkeletonKey = @"ff_esp_skeleton";
static NSString * const kDSFFEspWeaponKey = @"ff_esp_weapon";
static NSString * const kDSFFAimbotKey = @"ff_aimbot";
static NSString * const kDSFFHeadRateKey = @"ff_head_rate";
static NSString * const kDSFFAimSpeedKey = @"ff_aim_speed";
static NSString * const kDSFFSilentShowFovKey = @"ff_silent_show_fov";
static NSString * const kDSFFSilentFovKey = @"ff_silent_fov";
static NSString * const kDSFFMenuAnchorXKey = @"ff_menu_anchor_x";
static NSString * const kDSFFMenuAnchorYKey = @"ff_menu_anchor_y";
static NSString * const kDSFFMenuPanelXKey = @"ff_menu_panel_x";
static NSString * const kDSFFMenuPanelYKey = @"ff_menu_panel_y";
static const double kDSHostedMenuLevel = 10000020.0;
static const CGFloat kDSHostedMenuButtonSize = 22.0;
static const CGFloat kDSHostedMenuSymbolSize = 11.0;

static UIImage *ds_hosted_menu_toggle_image(void) {
    static UIImage *image = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIImage *symbol = [UIImage systemImageNamed:@"scope"];
        if (!symbol) symbol = [UIImage systemImageNamed:@"slider.horizontal.3"];
        if (symbol) {
            image = [symbol imageByApplyingSymbolConfiguration:
                [UIImageSymbolConfiguration
                    configurationWithPointSize:kDSHostedMenuSymbolSize
                                         weight:UIImageSymbolWeightSemibold]];
        }
    });
    return image;
}

@class DSESPMenuViewController;

// Interactive sibling of DSESPHostedWindow: touchable, still system/secure so
// SpringBoard can host it above the game.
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

@interface DSESPMenuViewController : UIViewController
- (void)dsSetExpanded:(BOOL)expanded;
- (void)dsApplyOrientation;
- (void)dsRefreshStatus;
- (BOOL)dsShouldAcceptHitView:(UIView *)hitView;
@end

@implementation DSESPMenuViewController {
    UIView *_contentView;
    UIView *_panelView;
    UIButton *_toggleButton;
    UIButton *_closeButton;
    UILabel *_titleLabel;
    UILabel *_statusLabel;
    UILabel *_espLabel;
    UISwitch *_espSwitch;
    UILabel *_boxLabel;
    UISwitch *_boxSwitch;
    UILabel *_lineLabel;
    UISwitch *_lineSwitch;
    UILabel *_healthLabel;
    UISwitch *_healthSwitch;
    UILabel *_nameDistLabel;
    UISwitch *_nameDistSwitch;
    UILabel *_botsLabel;
    UISwitch *_botsSwitch;
    UILabel *_skeletonLabel;
    UISwitch *_skeletonSwitch;
    UILabel *_weaponLabel;
    UISwitch *_weaponSwitch;
    UILabel *_aimbotLabel;
    UISwitch *_aimbotSwitch;
    UILabel *_showFovLabel;
    UISwitch *_showFovSwitch;
    UILabel *_fovLabel;
    UISlider *_fovSlider;
    UILabel *_speedLabel;
    UISlider *_speedSlider;
    UILabel *_headRateLabel;
    UISlider *_headRateSlider;
    UIButton *_resetButton;
    CGPoint _buttonAnchorUnit;
    CGPoint _panelAnchorUnit;
    CGPoint _dragStartAnchor;
    BOOL _hasButtonAnchor;
    BOOL _hasPanelAnchor;
    BOOL _hasAppliedOrientation;
    int _appliedOrientation;
    CGRect _appliedWindowBounds;
}

- (UILabel *)dsMakeRowLabel:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.textColor = [UIColor colorWithWhite:1.0 alpha:0.88];
    label.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    [_panelView addSubview:label];
    return label;
}

- (UISwitch *)dsMakeRowSwitch:(SEL)action {
    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.onTintColor = [UIColor colorWithRed:26/255.0 green:188/255.0 blue:156/255.0 alpha:1.0];
    sw.transform = CGAffineTransformMakeScale(0.8, 0.8);
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [_panelView addSubview:sw];
    return sw;
}

- (void)loadView {
    self.view = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.view.opaque = NO;
    self.view.backgroundColor = UIColor.clearColor;

    _contentView = [[UIView alloc] initWithFrame:self.view.bounds];
    _contentView.opaque = NO;
    _contentView.backgroundColor = UIColor.clearColor;
    [self.view addSubview:_contentView];

    _panelView = [[UIView alloc] initWithFrame:CGRectZero];
    _panelView.backgroundColor = [UIColor colorWithWhite:0.04 alpha:0.78];
    _panelView.layer.cornerRadius = 10.0;
    _panelView.layer.masksToBounds = YES;
    [_contentView addSubview:_panelView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = @"DarkFF ESP";
    _titleLabel.textColor = UIColor.whiteColor;
    _titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    _titleLabel.userInteractionEnabled = YES;
    UIPanGestureRecognizer *titlePan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(dsMenuPanelPanned:)];
    [_titleLabel addGestureRecognizer:titlePan];
    [_panelView addSubview:_titleLabel];

    _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeButton.tintColor = UIColor.whiteColor;
    UIImage *closeImage = [UIImage systemImageNamed:@"xmark"];
    if (closeImage) {
        closeImage = [closeImage imageByApplyingSymbolConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:13.0
                                                             weight:UIImageSymbolWeightSemibold]];
        [_closeButton setImage:closeImage forState:UIControlStateNormal];
    } else {
        [_closeButton setTitle:@"X" forState:UIControlStateNormal];
        [_closeButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }
    [_closeButton addTarget:self action:@selector(dsCloseTapped:)
           forControlEvents:UIControlEventTouchUpInside];
    [_panelView addSubview:_closeButton];

    _espLabel = [self dsMakeRowLabel:@"ESP Master"];
    _espSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _boxLabel = [self dsMakeRowLabel:@"ESP Box"];
    _boxSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _lineLabel = [self dsMakeRowLabel:@"ESP Line"];
    _lineSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _healthLabel = [self dsMakeRowLabel:@"ESP Health"];
    _healthSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _nameDistLabel = [self dsMakeRowLabel:@"Name & Dist"];
    _nameDistSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _botsLabel = [self dsMakeRowLabel:@"Show Bots"];
    _botsSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _skeletonLabel = [self dsMakeRowLabel:@"ESP Skeleton"];
    _skeletonSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _weaponLabel = [self dsMakeRowLabel:@"ESP Weapon"];
    _weaponSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _aimbotLabel = [self dsMakeRowLabel:@"Aimbot"];
    _aimbotSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _showFovLabel = [self dsMakeRowLabel:@"Show FOV"];
    _showFovSwitch = [self dsMakeRowSwitch:@selector(dsSettingSwitchChanged:)];

    _fovLabel = [self dsMakeRowLabel:@"Aim FOV: 85"];
    _fovSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    _fovSlider.minimumValue = 40.0f;
    _fovSlider.maximumValue = 280.0f;
    _fovSlider.value = 85.0f;
    _fovSlider.minimumTrackTintColor = [UIColor colorWithRed:26/255.0 green:188/255.0 blue:156/255.0 alpha:1.0];
    _fovSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [_fovSlider addTarget:self action:@selector(dsFovSliderChanged:)
         forControlEvents:UIControlEventValueChanged];
    [_panelView addSubview:_fovSlider];

    _speedLabel = [self dsMakeRowLabel:@"Aim Speed: 35%"];
    _speedSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    _speedSlider.minimumValue = 0.15f;
    _speedSlider.maximumValue = 1.00f;
    _speedSlider.value = 0.35f;
    _speedSlider.minimumTrackTintColor = [UIColor colorWithRed:26/255.0 green:188/255.0 blue:156/255.0 alpha:1.0];
    _speedSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [_speedSlider addTarget:self action:@selector(dsFovSliderChanged:)
           forControlEvents:UIControlEventValueChanged];
    [_panelView addSubview:_speedSlider];

    _headRateLabel = [self dsMakeRowLabel:@"Head Rate: 40%"];
    _headRateSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    _headRateSlider.minimumValue = 0.0f;
    _headRateSlider.maximumValue = 100.0f;
    _headRateSlider.value = 40.0f;
    _headRateSlider.minimumTrackTintColor = [UIColor colorWithRed:26/255.0 green:188/255.0 blue:156/255.0 alpha:1.0];
    _headRateSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [_headRateSlider addTarget:self action:@selector(dsFovSliderChanged:)
              forControlEvents:UIControlEventValueChanged];
    [_panelView addSubview:_headRateSlider];

    _resetButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_resetButton setTitle:@"Reset" forState:UIControlStateNormal];
    [_resetButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _resetButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    _resetButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    _resetButton.layer.cornerRadius = 8.0;
    _resetButton.layer.masksToBounds = YES;
    [_resetButton addTarget:self action:@selector(dsResetTapped:)
           forControlEvents:UIControlEventTouchUpInside];
    [_panelView addSubview:_resetButton];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.text = @"Waiting for Free Fire...";
    _statusLabel.textColor = [UIColor colorWithRed:0.65 green:0.95 blue:0.80 alpha:0.95];
    _statusLabel.font = [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightMedium];
    _statusLabel.numberOfLines = 2;
    _statusLabel.adjustsFontSizeToFitWidth = YES;
    _statusLabel.minimumScaleFactor = 0.75;
    [_panelView addSubview:_statusLabel];

    _toggleButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _toggleButton.backgroundColor = [UIColor colorWithWhite:0.04 alpha:0.78];
    _toggleButton.tintColor = UIColor.whiteColor;
    _toggleButton.layer.cornerRadius = 5.0;
    _toggleButton.layer.masksToBounds = YES;
    UIImage *image = ds_hosted_menu_toggle_image();
    if (image) {
        [_toggleButton setImage:image forState:UIControlStateNormal];
    } else {
        [_toggleButton setTitle:@"FF" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        _toggleButton.titleLabel.font = [UIFont systemFontOfSize:9.0 weight:UIFontWeightBold];
    }
    [_toggleButton addTarget:self action:@selector(dsToggleTapped:)
            forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *menuPan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(dsMenuButtonPanned:)];
    [_toggleButton addGestureRecognizer:menuPan];
    [_contentView addSubview:_toggleButton];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    auto loadBoolDefault = ^BOOL(NSString *key, BOOL fallback) {
        id val = [defaults objectForKey:key];
        return val ? [val boolValue] : fallback;
    };
    _espSwitch.on = loadBoolDefault(kDSFFEspEnabledKey, YES);
    _boxSwitch.on = loadBoolDefault(kDSFFEspBoxKey, YES);
    _lineSwitch.on = loadBoolDefault(kDSFFEspLineKey, YES);
    _healthSwitch.on = loadBoolDefault(kDSFFEspHealthKey, YES);
    _nameDistSwitch.on = loadBoolDefault(kDSFFEspNameDistKey, YES);
    _botsSwitch.on = loadBoolDefault(kDSFFEspShowBotsKey, YES);
    _skeletonSwitch.on = loadBoolDefault(kDSFFEspSkeletonKey, YES);
    _weaponSwitch.on = loadBoolDefault(kDSFFEspWeaponKey, YES);
    _aimbotSwitch.on = loadBoolDefault(kDSFFAimbotKey, NO);
    _showFovSwitch.on = loadBoolDefault(kDSFFSilentShowFovKey, YES);
    id storedFov = [defaults objectForKey:kDSFFSilentFovKey];
    float fovVal = storedFov ? [storedFov floatValue] : 85.0f;
    if (!isfinite(fovVal) || fovVal < 40.0f || fovVal > 280.0f) fovVal = 85.0f;
    _fovSlider.value = fovVal;
    _fovLabel.text = [NSString stringWithFormat:@"Aim FOV: %.0f", fovVal];
    id storedSpeed = [defaults objectForKey:kDSFFAimSpeedKey];
    float speedVal = storedSpeed ? [storedSpeed floatValue] : 0.35f;
    if (!isfinite(speedVal) || speedVal < 0.15f || speedVal > 1.00f) speedVal = 0.35f;
    _speedSlider.value = speedVal;
    _speedLabel.text = [NSString stringWithFormat:@"Aim Speed: %.0f%%", speedVal * 100.0f];
    id storedHeadRate = [defaults objectForKey:kDSFFHeadRateKey];
    float headRateVal = storedHeadRate ? [storedHeadRate floatValue] : 40.0f;
    if (!isfinite(headRateVal) || headRateVal < 0.0f || headRateVal > 100.0f) headRateVal = 40.0f;
    _headRateSlider.value = headRateVal;
    _headRateLabel.text = [NSString stringWithFormat:@"Head Rate: %.0f%%", headRateVal];

    id storedAnchorX = [defaults objectForKey:kDSFFMenuAnchorXKey];
    id storedAnchorY = [defaults objectForKey:kDSFFMenuAnchorYKey];
    if (storedAnchorX && storedAnchorY) {
        CGFloat x = (CGFloat)[storedAnchorX doubleValue];
        CGFloat y = (CGFloat)[storedAnchorY doubleValue];
        if (isfinite(x) && isfinite(y) && x >= 0.0 && x <= 1.0 &&
            y >= 0.0 && y <= 1.0) {
            _buttonAnchorUnit = CGPointMake(x, y);
            _hasButtonAnchor = YES;
        }
    }
    id storedPanelX = [defaults objectForKey:kDSFFMenuPanelXKey];
    id storedPanelY = [defaults objectForKey:kDSFFMenuPanelYKey];
    if (storedPanelX && storedPanelY) {
        CGFloat x = (CGFloat)[storedPanelX doubleValue];
        CGFloat y = (CGFloat)[storedPanelY doubleValue];
        if (isfinite(x) && isfinite(y) && x >= 0.0 && x <= 1.0 &&
            y >= 0.0 && y <= 1.0) {
            _panelAnchorUnit = CGPointMake(x, y);
            _hasPanelAnchor = YES;
        }
    }

    [self dsSyncSettingsToReader];
    [self dsSetExpanded:g_hostedMenuExpanded];
    [self dsApplyOrientation];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self dsApplyOrientation];
}

- (BOOL)prefersStatusBarHidden { return YES; }

- (void)dsSyncSettingsToReader {
    ds_ff_esp_set_enabled(_espSwitch.on);
    ds_ff_esp_set_box(_boxSwitch.on);
    ds_ff_esp_set_line(_lineSwitch.on);
    ds_ff_esp_set_health(_healthSwitch.on);
    ds_ff_esp_set_name_dist(_nameDistSwitch.on);
    ds_ff_esp_set_show_bots(_botsSwitch.on);
    ds_ff_esp_set_skeleton(_skeletonSwitch.on);
    ds_ff_esp_set_weapon(_weaponSwitch.on);
    int headRateInt = (int)lroundf(_headRateSlider.value);
    ds_ff_aimbot_set_enabled(_aimbotSwitch.on);
    ds_ff_head_rate_set(headRateInt);
    ds_ff_silent_show_fov_set_enabled(_showFovSwitch.on);
    ds_ff_silent_set_fov(_fovSlider.value);
    ds_ff_aim_speed_set(_speedSlider.value);
    _fovLabel.text = [NSString stringWithFormat:@"Aim FOV: %.0f", _fovSlider.value];
    _speedLabel.text = [NSString stringWithFormat:@"Aim Speed: %.0f%%", _speedSlider.value * 100.0f];
    _headRateLabel.text = [NSString stringWithFormat:@"Head Rate: %d%%", headRateInt];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:_espSwitch.on forKey:kDSFFEspEnabledKey];
    [defaults setBool:_boxSwitch.on forKey:kDSFFEspBoxKey];
    [defaults setBool:_lineSwitch.on forKey:kDSFFEspLineKey];
    [defaults setBool:_healthSwitch.on forKey:kDSFFEspHealthKey];
    [defaults setBool:_nameDistSwitch.on forKey:kDSFFEspNameDistKey];
    [defaults setBool:_botsSwitch.on forKey:kDSFFEspShowBotsKey];
    [defaults setBool:_skeletonSwitch.on forKey:kDSFFEspSkeletonKey];
    [defaults setBool:_weaponSwitch.on forKey:kDSFFEspWeaponKey];
    [defaults setBool:_aimbotSwitch.on forKey:kDSFFAimbotKey];
    [defaults setBool:_showFovSwitch.on forKey:kDSFFSilentShowFovKey];
    [defaults setFloat:_fovSlider.value forKey:kDSFFSilentFovKey];
    [defaults setFloat:_speedSlider.value forKey:kDSFFAimSpeedKey];
    [defaults setFloat:(float)headRateInt forKey:kDSFFHeadRateKey];
}

- (void)dsSetExpanded:(BOOL)expanded {
    BOOL desiredPanelHidden = !expanded;
    BOOL changed = g_hostedMenuExpanded != expanded ||
                   _panelView.hidden != desiredPanelHidden;
    g_hostedMenuExpanded = expanded;
    if (!changed) return;
    _panelView.hidden = desiredPanelHidden;
    [self dsLayoutMenu];
}

- (void)dsLayoutMenu {
    CGRect bounds = _contentView.bounds;
    CGFloat boundsW = CGRectGetWidth(bounds);
    CGFloat boundsH = CGRectGetHeight(bounds);
    CGFloat panelW = MIN((CGFloat)236.0, MAX((CGFloat)204.0, boundsW - 28.0));
    CGFloat maxPanelH = MAX((CGFloat)300.0, boundsH - 12.0);
    CGFloat panelH = MIN((CGFloat)468.0, maxPanelH);
    CGFloat defaultPanelY = MIN((CGFloat)64.0,
        MAX((CGFloat)10.0, boundsH - panelH - 10.0));
    CGPoint buttonAnchor = _hasButtonAnchor
        ? CGPointMake(_buttonAnchorUnit.x * boundsW,
                      _buttonAnchorUnit.y * boundsH)
        : CGPointMake(14.0 + kDSHostedMenuButtonSize * 0.5,
                      defaultPanelY + 24.0 + kDSHostedMenuButtonSize * 0.5);
    CGFloat buttonHalf = kDSHostedMenuButtonSize * 0.5;
    buttonAnchor.x = MIN(MAX(buttonAnchor.x, buttonHalf + 4.0),
                         boundsW - buttonHalf - 4.0);
    buttonAnchor.y = MIN(MAX(buttonAnchor.y, buttonHalf + 4.0),
                         boundsH - buttonHalf - 4.0);
    _buttonAnchorUnit = CGPointMake(buttonAnchor.x / MAX(boundsW, 1.0),
                                    buttonAnchor.y / MAX(boundsH, 1.0));
    _toggleButton.bounds = CGRectMake(0, 0, kDSHostedMenuButtonSize,
                                       kDSHostedMenuButtonSize);
    _toggleButton.center = buttonAnchor;
    if (!g_hostedMenuExpanded) {
        _panelView.frame = CGRectZero;
        return;
    }

    CGPoint panelAnchor = _hasPanelAnchor
        ? CGPointMake(_panelAnchorUnit.x * boundsW, _panelAnchorUnit.y * boundsH)
        : CGPointMake(14.0 + panelW * 0.5, defaultPanelY + panelH * 0.5);
    panelAnchor.x = MIN(MAX(panelAnchor.x, panelW * 0.5 + 10.0),
                        boundsW - panelW * 0.5 - 10.0);
    panelAnchor.y = MIN(MAX(panelAnchor.y, panelH * 0.5 + 10.0),
                        boundsH - panelH * 0.5 - 10.0);
    _panelAnchorUnit = CGPointMake(panelAnchor.x / MAX(boundsW, 1.0),
                                   panelAnchor.y / MAX(boundsH, 1.0));
    CGFloat panelX = panelAnchor.x - panelW * 0.5;
    CGFloat panelY = panelAnchor.y - panelH * 0.5;
    _panelView.frame = CGRectMake(panelX, panelY, panelW, panelH);

    CGRect pb = _panelView.bounds;
    CGFloat pw = CGRectGetWidth(pb);
    _titleLabel.frame = CGRectMake(13.0, 8.0, pw - 58.0, 26.0);
    _closeButton.frame = CGRectMake(pw - 40.0, 4.0, 34.0, 34.0);

    NSArray<UILabel *> *labels = @[
        _espLabel, _boxLabel, _skeletonLabel, _weaponLabel, _lineLabel, _healthLabel,
        _nameDistLabel, _botsLabel, _aimbotLabel, _showFovLabel
    ];
    NSArray<UISwitch *> *switches = @[
        _espSwitch, _boxSwitch, _skeletonSwitch, _weaponSwitch, _lineSwitch, _healthSwitch,
        _nameDistSwitch, _botsSwitch, _aimbotSwitch, _showFovSwitch
    ];
    CGFloat rowStep = MIN((CGFloat)23.0, MAX((CGFloat)17.0, (CGRectGetHeight(pb) - 210.0) / (CGFloat)labels.count));
    for (NSUInteger i = 0; i < labels.count; i++) {
        CGFloat y = 35.0 + (CGFloat)i * rowStep;
        labels[i].frame = CGRectMake(13.0, y, pw - 82.0, 17.0);
        switches[i].frame = CGRectMake(pw - 62.0, y - 6.0, 51.0, 31.0);
    }
    CGFloat fovY = 35.0 + (CGFloat)labels.count * rowStep + 2.0;
    _fovLabel.frame = CGRectMake(13.0, fovY, pw - 26.0, 14.0);
    _fovSlider.frame = CGRectMake(13.0, fovY + 14.0, pw - 26.0, 19.0);
    CGFloat speedY = fovY + 35.0;
    _speedLabel.frame = CGRectMake(13.0, speedY, pw - 26.0, 14.0);
    _speedSlider.frame = CGRectMake(13.0, speedY + 14.0, pw - 26.0, 19.0);
    CGFloat headY = speedY + 35.0;
    _headRateLabel.frame = CGRectMake(13.0, headY, pw - 26.0, 14.0);
    _headRateSlider.frame = CGRectMake(13.0, headY + 14.0, pw - 26.0, 19.0);

    _statusLabel.frame = CGRectMake(13.0, CGRectGetHeight(pb) - 56.0, pw - 26.0, 20.0);
    _resetButton.frame = CGRectMake(13.0, CGRectGetHeight(pb) - 31.0, pw - 26.0, 24.0);
}

- (void)dsRefreshStatus {
    if (!_statusLabel || !g_hostedMenuExpanded) return;
    char buf[128] = {};
    ds_ff_copy_status(buf, sizeof(buf));
    if (buf[0] != '\0') {
        _statusLabel.text = [NSString stringWithUTF8String:buf] ?: @"";
    }
}

- (void)dsToggleTapped:(UIButton *)sender {
    (void)sender;
    ds_hosted_menu_set_expanded(!g_hostedMenuExpanded);
}

- (void)dsCloseTapped:(UIButton *)sender {
    (void)sender;
    ds_hosted_menu_set_expanded(NO);
}

- (void)dsSettingSwitchChanged:(UISwitch *)sender {
    (void)sender;
    [self dsSyncSettingsToReader];
}

- (void)dsFovSliderChanged:(UISlider *)sender {
    (void)sender;
    [self dsSyncSettingsToReader];
}

- (void)dsResetTapped:(UIButton *)sender {
    (void)sender;
    _espSwitch.on = YES;
    _boxSwitch.on = YES;
    _lineSwitch.on = YES;
    _healthSwitch.on = YES;
    _nameDistSwitch.on = YES;
    _botsSwitch.on = YES;
    _skeletonSwitch.on = YES;
    _weaponSwitch.on = YES;
    _aimbotSwitch.on = NO;
    _showFovSwitch.on = YES;
    _fovSlider.value = 85.0f;
    _speedSlider.value = 0.35f;
    _headRateSlider.value = 40.0f;
    [self dsSyncSettingsToReader];
}

- (void)dsMenuButtonPanned:(UIPanGestureRecognizer *)gesture {
    CGRect bounds = _contentView.bounds;
    CGFloat boundsW = CGRectGetWidth(bounds);
    CGFloat boundsH = CGRectGetHeight(bounds);
    if (boundsW <= 0.0 || boundsH <= 0.0) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _dragStartAnchor = CGPointMake(_buttonAnchorUnit.x * boundsW,
                                       _buttonAnchorUnit.y * boundsH);
    }
    CGPoint translation = [gesture translationInView:_contentView];
    CGPoint anchor = CGPointMake(_dragStartAnchor.x + translation.x,
                                 _dragStartAnchor.y + translation.y);
    CGFloat half = kDSHostedMenuButtonSize * 0.5;
    anchor.x = MIN(MAX(anchor.x, half + 4.0), boundsW - half - 4.0);
    anchor.y = MIN(MAX(anchor.y, half + 4.0), boundsH - half - 4.0);
    _buttonAnchorUnit = CGPointMake(anchor.x / boundsW, anchor.y / boundsH);
    _hasButtonAnchor = YES;
    [self dsLayoutMenu];
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setDouble:_buttonAnchorUnit.x forKey:kDSFFMenuAnchorXKey];
        [defaults setDouble:_buttonAnchorUnit.y forKey:kDSFFMenuAnchorYKey];
    }
}

- (void)dsMenuPanelPanned:(UIPanGestureRecognizer *)gesture {
    CGRect bounds = _contentView.bounds;
    CGFloat boundsW = CGRectGetWidth(bounds);
    CGFloat boundsH = CGRectGetHeight(bounds);
    if (boundsW <= 0.0 || boundsH <= 0.0) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _dragStartAnchor = CGPointMake(_panelAnchorUnit.x * boundsW,
                                       _panelAnchorUnit.y * boundsH);
    }
    CGPoint translation = [gesture translationInView:_contentView];
    CGFloat panelW = CGRectGetWidth(_panelView.bounds);
    CGFloat panelH = CGRectGetHeight(_panelView.bounds);
    CGPoint anchor = CGPointMake(_dragStartAnchor.x + translation.x,
                                 _dragStartAnchor.y + translation.y);
    anchor.x = MIN(MAX(anchor.x, panelW * 0.5 + 10.0),
                       boundsW - panelW * 0.5 - 10.0);
    anchor.y = MIN(MAX(anchor.y, panelH * 0.5 + 10.0),
                       boundsH - panelH * 0.5 - 10.0);
    _panelAnchorUnit = CGPointMake(anchor.x / boundsW, anchor.y / boundsH);
    _hasPanelAnchor = YES;
    [self dsLayoutMenu];
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setDouble:_panelAnchorUnit.x forKey:kDSFFMenuPanelXKey];
        [defaults setDouble:_panelAnchorUnit.y forKey:kDSFFMenuPanelYKey];
    }
}

- (void)dsApplyOrientation {
    if (!_contentView) return;
    CGRect windowBounds = self.view.bounds;
    int orientation = (int)ds_active_orientation();
    if (_hasAppliedOrientation && _appliedOrientation == orientation &&
        CGRectEqualToRect(_appliedWindowBounds, windowBounds)) return;
    _hasAppliedOrientation = YES;
    _appliedOrientation = orientation;
    _appliedWindowBounds = windowBounds;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _contentView.center = CGPointMake(CGRectGetWidth(windowBounds) * 0.5,
                                      CGRectGetHeight(windowBounds) * 0.5);
    if (UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)orientation)) {
        _contentView.bounds = CGRectMake(0, 0, CGRectGetHeight(windowBounds),
                                         CGRectGetWidth(windowBounds));
        double angle = (orientation == UIInterfaceOrientationLandscapeLeft)
            ? -M_PI_2 : M_PI_2;
        _contentView.transform = CGAffineTransformMakeRotation(angle);
    } else {
        _contentView.bounds = windowBounds;
        _contentView.transform = CGAffineTransformIdentity;
    }
    [CATransaction commit];
    [self dsLayoutMenu];
}

- (BOOL)dsShouldAcceptHitView:(UIView *)hitView {
    if (!hitView || hitView == self.view || hitView == _contentView) return NO;
    for (UIView *view = hitView; view; view = view.superview) {
        if (view == _toggleButton) return YES;
        if (view == _panelView) return g_hostedMenuExpanded;
    }
    return NO;
}

@end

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
    [g_hostedMenuViewController dsSetExpanded:expanded];
    [g_hostedMenuViewController dsApplyOrientation];
    [CATransaction commit];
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

// Persistent Free Fire ESP layers
static CAShapeLayer *g_ffBoxNormalLayer = nil;
static CAShapeLayer *g_ffBoxKnockedLayer = nil;
static CAShapeLayer *g_ffBoxBotLayer = nil;
static CAShapeLayer *g_ffSkeletonLayer = nil;
static CAShapeLayer *g_ffSkeletonKnockedLayer = nil;
static CAShapeLayer *g_ffLineLayer = nil;
static CAShapeLayer *g_ffHealthBgLayer = nil;
static CAShapeLayer *g_ffHealthHighLayer = nil;
static CAShapeLayer *g_ffHealthMidLayer = nil;
static CAShapeLayer *g_ffHealthLowLayer = nil;
static CAShapeLayer *g_ffFovCircleLayer = nil;
static CATextLayer  *g_ffNameLabels[kDSFFMaxPlayers] = {};
static CATextLayer  *g_ffWeaponLabels[kDSFFMaxPlayers] = {};
static CATextLayer  *g_ffCounterLabel = nil;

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

#pragma mark - Free Fire ESP render

static void ds_hosted_ff_hide_all(void) {
    if (g_ffBoxNormalLayer) g_ffBoxNormalLayer.path = NULL;
    if (g_ffBoxKnockedLayer) g_ffBoxKnockedLayer.path = NULL;
    if (g_ffBoxBotLayer) g_ffBoxBotLayer.path = NULL;
    if (g_ffSkeletonLayer) g_ffSkeletonLayer.path = NULL;
    if (g_ffSkeletonKnockedLayer) g_ffSkeletonKnockedLayer.path = NULL;
    if (g_ffLineLayer) g_ffLineLayer.path = NULL;
    if (g_ffHealthBgLayer) g_ffHealthBgLayer.path = NULL;
    if (g_ffHealthHighLayer) g_ffHealthHighLayer.path = NULL;
    if (g_ffHealthMidLayer) g_ffHealthMidLayer.path = NULL;
    if (g_ffHealthLowLayer) g_ffHealthLowLayer.path = NULL;
    if (g_ffFovCircleLayer) g_ffFovCircleLayer.path = NULL;
    for (int i = 0; i < kDSFFMaxPlayers; i++) {
        if (g_ffNameLabels[i] && !g_ffNameLabels[i].hidden) {
            g_ffNameLabels[i].hidden = YES;
        }
        if (g_ffWeaponLabels[i] && !g_ffWeaponLabels[i].hidden) {
            g_ffWeaponLabels[i].hidden = YES;
        }
    }
    if (g_ffCounterLabel && !g_ffCounterLabel.hidden) {
        g_ffCounterLabel.hidden = YES;
    }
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
    ds_ff_set_viewport_size((float)width, (float)height);

    // Draw Aim FOV circle independently of ESP Master / enemy count.
    if (g_ffFovCircleLayer) {
        if (ds_ff_aimbot_enabled() && ds_ff_silent_show_fov_enabled()) {
            CGFloat radius = (CGFloat)ds_ff_silent_fov();
            CGRect fovRect = CGRectMake(width * 0.5 - radius,
                                        height * 0.5 - radius,
                                        radius * 2.0, radius * 2.0);
            CGPathRef fovPath = CGPathCreateWithEllipseInRect(fovRect, NULL);
            g_ffFovCircleLayer.path = fovPath;
            CGPathRelease(fovPath);
        } else {
            g_ffFovCircleLayer.path = NULL;
        }
    }

    if (!ds_ff_esp_enabled()) {
        if (g_ffBoxNormalLayer) g_ffBoxNormalLayer.path = NULL;
        if (g_ffBoxKnockedLayer) g_ffBoxKnockedLayer.path = NULL;
        if (g_ffBoxBotLayer) g_ffBoxBotLayer.path = NULL;
        if (g_ffSkeletonLayer) g_ffSkeletonLayer.path = NULL;
        if (g_ffSkeletonKnockedLayer) g_ffSkeletonKnockedLayer.path = NULL;
        if (g_ffLineLayer) g_ffLineLayer.path = NULL;
        if (g_ffHealthBgLayer) g_ffHealthBgLayer.path = NULL;
        if (g_ffHealthHighLayer) g_ffHealthHighLayer.path = NULL;
        if (g_ffHealthMidLayer) g_ffHealthMidLayer.path = NULL;
        if (g_ffHealthLowLayer) g_ffHealthLowLayer.path = NULL;
        for (int i = 0; i < kDSFFMaxPlayers; i++) {
            if (g_ffNameLabels[i] && !g_ffNameLabels[i].hidden) g_ffNameLabels[i].hidden = YES;
            if (g_ffWeaponLabels[i] && !g_ffWeaponLabels[i].hidden) g_ffWeaponLabels[i].hidden = YES;
        }
        if (g_ffCounterLabel && !g_ffCounterLabel.hidden) g_ffCounterLabel.hidden = YES;
        return;
    }

    DSFFProjectedPlayer players[kDSFFMaxPlayers] = {};
    uint64_t epoch = 0;
    int totalEnemyCount = 0;
    int count = ds_ff_copy_projected_players(players, &epoch, &totalEnemyCount);
    if (count <= 0 && totalEnemyCount <= 0) {
        if (g_ffBoxNormalLayer) g_ffBoxNormalLayer.path = NULL;
        if (g_ffBoxKnockedLayer) g_ffBoxKnockedLayer.path = NULL;
        if (g_ffBoxBotLayer) g_ffBoxBotLayer.path = NULL;
        if (g_ffSkeletonLayer) g_ffSkeletonLayer.path = NULL;
        if (g_ffSkeletonKnockedLayer) g_ffSkeletonKnockedLayer.path = NULL;
        if (g_ffLineLayer) g_ffLineLayer.path = NULL;
        if (g_ffHealthBgLayer) g_ffHealthBgLayer.path = NULL;
        if (g_ffHealthHighLayer) g_ffHealthHighLayer.path = NULL;
        if (g_ffHealthMidLayer) g_ffHealthMidLayer.path = NULL;
        if (g_ffHealthLowLayer) g_ffHealthLowLayer.path = NULL;
        for (int i = 0; i < kDSFFMaxPlayers; i++) {
            if (g_ffNameLabels[i] && !g_ffNameLabels[i].hidden) g_ffNameLabels[i].hidden = YES;
            if (g_ffWeaponLabels[i] && !g_ffWeaponLabels[i].hidden) g_ffWeaponLabels[i].hidden = YES;
        }
        if (g_ffCounterLabel && !g_ffCounterLabel.hidden) g_ffCounterLabel.hidden = YES;
        return;
    }
    if (count < 0) count = 0;
    if (count > kDSFFMaxPlayers) count = kDSFFMaxPlayers;

    bool drawBox = ds_ff_esp_box_enabled();
    bool drawSkeleton = ds_ff_esp_skeleton_enabled();
    bool drawWeapon = ds_ff_esp_weapon_enabled();
    bool drawLine = ds_ff_esp_line_enabled();
    bool drawHealth = ds_ff_esp_health_enabled();
    bool drawNameDist = ds_ff_esp_name_dist_enabled();

    CGMutablePathRef boxNormalPath = drawBox ? CGPathCreateMutable() : NULL;
    CGMutablePathRef boxKnockedPath = drawBox ? CGPathCreateMutable() : NULL;
    CGMutablePathRef boxBotPath = drawBox ? CGPathCreateMutable() : NULL;
    CGMutablePathRef skelNormalPath = drawSkeleton ? CGPathCreateMutable() : NULL;
    CGMutablePathRef skelKnockedPath = drawSkeleton ? CGPathCreateMutable() : NULL;
    CGMutablePathRef linePath = drawLine ? CGPathCreateMutable() : NULL;
    CGMutablePathRef hpBgPath = drawHealth ? CGPathCreateMutable() : NULL;
    CGMutablePathRef hpHighPath = drawHealth ? CGPathCreateMutable() : NULL;
    CGMutablePathRef hpMidPath = drawHealth ? CGPathCreateMutable() : NULL;
    CGMutablePathRef hpLowPath = drawHealth ? CGPathCreateMutable() : NULL;

    static UIFont *s_fontSmall = nil;
    static UIFont *s_fontMid = nil;
    static UIFont *s_fontLarge = nil;
    static UIFont *s_weaponSmall = nil;
    static UIFont *s_weaponMid = nil;
    static UIFont *s_weaponLarge = nil;
    static UIFont *s_counterFont = nil;
    static NSMutableParagraphStyle *s_centerStyle = nil;
    static dispatch_once_t fontOnce;
    dispatch_once(&fontOnce, ^{
        s_fontSmall   = [UIFont systemFontOfSize:8.5 weight:UIFontWeightSemibold];
        s_fontMid     = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
        s_fontLarge   = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
        s_weaponSmall = [UIFont systemFontOfSize:8.0 weight:UIFontWeightBold];
        s_weaponMid   = [UIFont systemFontOfSize:9.5 weight:UIFontWeightBold];
        s_weaponLarge = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        s_counterFont = [UIFont boldSystemFontOfSize:14.0];
        s_centerStyle = [[NSMutableParagraphStyle alloc] init];
        s_centerStyle.alignment = NSTextAlignmentCenter;
        s_centerStyle.lineBreakMode = NSLineBreakByTruncatingTail;
        s_centerStyle.lineSpacing = 0.5;
    });

    auto addCornerBox = [](CGMutablePathRef path, CGRect r) {
        if (!path) return;
        CGFloat x1 = CGRectGetMinX(r);
        CGFloat y1 = CGRectGetMinY(r);
        CGFloat x2 = CGRectGetMaxX(r);
        CGFloat y2 = CGRectGetMaxY(r);
        CGFloat cw = MIN(CGRectGetWidth(r) * 0.28, 16.0);
        CGFloat ch = MIN(CGRectGetHeight(r) * 0.22, 16.0);
        if (cw < 3.0) cw = 3.0;
        if (ch < 3.0) ch = 3.0;
        // Top-Left corner
        CGPathMoveToPoint(path, NULL, x1, y1 + ch);
        CGPathAddLineToPoint(path, NULL, x1, y1);
        CGPathAddLineToPoint(path, NULL, x1 + cw, y1);
        // Top-Right corner
        CGPathMoveToPoint(path, NULL, x2 - cw, y1);
        CGPathAddLineToPoint(path, NULL, x2, y1);
        CGPathAddLineToPoint(path, NULL, x2, y1 + ch);
        // Bottom-Left corner
        CGPathMoveToPoint(path, NULL, x1, y2 - ch);
        CGPathAddLineToPoint(path, NULL, x1, y2);
        CGPathAddLineToPoint(path, NULL, x1 + cw, y2);
        // Bottom-Right corner
        CGPathMoveToPoint(path, NULL, x2 - cw, y2);
        CGPathAddLineToPoint(path, NULL, x2, y2);
        CGPathAddLineToPoint(path, NULL, x2, y2 - ch);
    };

    int visibleCount = 0;
    for (int i = 0; i < count; i++) {
        const DSFFProjectedPlayer &p = players[i];
        CATextLayer *label = g_ffNameLabels[i];
        CATextLayer *weaponLabel = g_ffWeaponLabels[i];
        if (!p.visible) {
            if (label && !label.hidden) label.hidden = YES;
            if (weaponLabel && !weaponLabel.hidden) weaponLabel.hidden = YES;
            continue;
        }

        CGFloat headX = (CGFloat)p.headU * width;
        CGFloat headY = (CGFloat)p.headV * height;
        CGFloat footX = (CGFloat)p.footU * width;
        CGFloat footY = (CGFloat)p.footV * height;

        CGFloat boxH = fabs(footY - headY);
        if (boxH < 12.0) boxH = 12.0;
        if (boxH > height * 0.95) boxH = height * 0.95;
        CGFloat boxW = boxH * 0.52;
        CGFloat centerX = (headX + footX) * 0.5;
        CGFloat topY = MIN(headY, footY);
        CGFloat bottomY = topY + boxH;
        CGRect boxRect = CGRectMake(centerX - boxW * 0.5, topY, boxW, boxH);

        visibleCount++;

        if (drawBox) {
            CGMutablePathRef targetPath = p.knocked ? boxKnockedPath
                                        : (p.isBot ? boxBotPath : boxNormalPath);
            addCornerBox(targetPath, boxRect);
        }

        if (drawSkeleton && (p.boneSegCount > 0 || p.hasSkelHead)) {
            CGMutablePathRef skelPath = p.knocked ? skelKnockedPath : skelNormalPath;
            if (skelPath) {
                int segs = MIN(p.boneSegCount, kDSFFMaxBoneSegments);
                for (int s = 0; s < segs; s++) {
                    const DSFFBoneSeg &seg = p.boneSegs[s];
                    CGPathMoveToPoint(skelPath, NULL,
                                      (CGFloat)seg.u1 * width, (CGFloat)seg.v1 * height);
                    CGPathAddLineToPoint(skelPath, NULL,
                                         (CGFloat)seg.u2 * width, (CGFloat)seg.v2 * height);
                }
                if (p.hasSkelHead) {
                    CGFloat hx = (CGFloat)p.skelHeadU * width;
                    CGFloat hy = (CGFloat)p.skelHeadV * height;
                    CGFloat hr = MIN(MAX((CGFloat)p.skelHeadR * height, 2.5), 26.0);
                    CGPathAddEllipseInRect(skelPath, NULL,
                                           CGRectMake(hx - hr, hy - hr, hr * 2.0, hr * 2.0));
                }
            }
        }

        if (drawLine && linePath) {
            CGPathMoveToPoint(linePath, NULL, width * 0.5, 0.0);
            CGPathAddLineToPoint(linePath, NULL, centerX, topY);
        }

        if (drawHealth && p.hpValid && hpBgPath) {
            float maxHp = p.maxHp > 0 ? (float)p.maxHp : 200.0f;
            float ratio = fminf(fmaxf((float)p.hp / maxHp, 0.0f), 1.0f);
            CGFloat barW = 3.0;
            CGFloat barX = CGRectGetMinX(boxRect) - barW - 2.0;
            CGRect bgRect = CGRectMake(barX, topY, barW, boxH);
            CGPathAddRect(hpBgPath, NULL, bgRect);

            CGFloat fillH = boxH * (CGFloat)ratio;
            CGRect fillRect = CGRectMake(barX, topY + (boxH - fillH), barW, fillH);
            CGMutablePathRef fillPath = ratio > 0.6f ? hpHighPath
                                      : (ratio > 0.3f ? hpMidPath : hpLowPath);
            if (fillPath && fillH > 0.5) {
                CGPathAddRect(fillPath, NULL, fillRect);
            }
        }

        // Dynamic typography scale by box height (clear up close, compact far away)
        UIFont *nameFont = boxH >= 110.0 ? s_fontLarge : (boxH >= 48.0 ? s_fontMid : s_fontSmall);
        UIFont *weaponFont = boxH >= 110.0 ? s_weaponLarge : (boxH >= 48.0 ? s_weaponMid : s_weaponSmall);
        CGFloat labelW = boxH >= 110.0 ? 180.0 : (boxH >= 48.0 ? 145.0 : 115.0);

        // Weapon name ABOVE the 4-corner box
        if (drawWeapon && weaponLabel && p.weapon[0] != '\0') {
            NSString *wpnStr = [NSString stringWithUTF8String:p.weapon];
            if (wpnStr && wpnStr.length > 0) {
                NSDictionary *wAttrs = @{
                    NSFontAttributeName: weaponFont,
                    NSForegroundColorAttributeName: UIColor.whiteColor,
                    NSStrokeColorAttributeName: [UIColor colorWithWhite:0.0 alpha:0.95],
                    NSStrokeWidthAttributeName: @(-3.0),
                    NSParagraphStyleAttributeName: s_centerStyle,
                };
                CGFloat wH = ceil(weaponFont.lineHeight) + 2.0;
                weaponLabel.string = [[NSAttributedString alloc] initWithString:wpnStr attributes:wAttrs];
                weaponLabel.frame = CGRectMake(centerX - labelW * 0.5, topY - wH - 2.0, labelW, wH);
                if (weaponLabel.hidden) weaponLabel.hidden = NO;
            } else if (!weaponLabel.hidden) {
                weaponLabel.hidden = YES;
            }
        } else if (weaponLabel && !weaponLabel.hidden) {
            weaponLabel.hidden = YES;
        }

        // Name + Distance stacked BELOW the 4-corner box
        if (drawNameDist && label) {
            NSString *nameStr = [NSString stringWithUTF8String:p.name];
            if (!nameStr || nameStr.length == 0) {
                nameStr = p.isBot ? @"BOT" : @"Enemy";
            }
            UIColor *nameColor = p.knocked
                ? UIColor.orangeColor
                : (p.isBot ? [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0] : UIColor.whiteColor);
            NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:nameStr attributes:@{
                NSFontAttributeName: nameFont,
                NSForegroundColorAttributeName: nameColor,
                NSStrokeColorAttributeName: [UIColor colorWithWhite:0.0 alpha:0.95],
                NSStrokeWidthAttributeName: @(-3.0),
                NSParagraphStyleAttributeName: s_centerStyle,
            }];
            int lineCount = 1;
            if (p.distance > 0.5f) {
                NSString *distStr = [NSString stringWithFormat:@"\n%.0fm", p.distance];
                [attr appendAttributedString:[[NSAttributedString alloc] initWithString:distStr attributes:@{
                    NSFontAttributeName: nameFont,
                    NSForegroundColorAttributeName: UIColor.whiteColor,
                    NSStrokeColorAttributeName: [UIColor colorWithWhite:0.0 alpha:0.95],
                    NSStrokeWidthAttributeName: @(-3.0),
                    NSParagraphStyleAttributeName: s_centerStyle,
                }]];
                lineCount = 2;
            }
            CGFloat totalH = ceil(nameFont.lineHeight * lineCount) + 4.0;
            label.string = attr;
            label.frame = CGRectMake(centerX - labelW * 0.5, bottomY + 2.0, labelW, totalH);
            if (label.hidden) label.hidden = NO;
        } else if (label && !label.hidden) {
            label.hidden = YES;
        }
    }

    for (int i = count; i < kDSFFMaxPlayers; i++) {
        if (g_ffNameLabels[i] && !g_ffNameLabels[i].hidden) {
            g_ffNameLabels[i].hidden = YES;
        }
        if (g_ffWeaponLabels[i] && !g_ffWeaponLabels[i].hidden) {
            g_ffWeaponLabels[i].hidden = YES;
        }
    }

    if (g_ffBoxNormalLayer) g_ffBoxNormalLayer.path = boxNormalPath;
    if (g_ffBoxKnockedLayer) g_ffBoxKnockedLayer.path = boxKnockedPath;
    if (g_ffBoxBotLayer) g_ffBoxBotLayer.path = boxBotPath;
    if (g_ffSkeletonLayer) g_ffSkeletonLayer.path = skelNormalPath;
    if (g_ffSkeletonKnockedLayer) g_ffSkeletonKnockedLayer.path = skelKnockedPath;
    if (g_ffLineLayer) g_ffLineLayer.path = linePath;
    if (g_ffHealthBgLayer) g_ffHealthBgLayer.path = hpBgPath;
    if (g_ffHealthHighLayer) g_ffHealthHighLayer.path = hpHighPath;
    if (g_ffHealthMidLayer) g_ffHealthMidLayer.path = hpMidPath;
    if (g_ffHealthLowLayer) g_ffHealthLowLayer.path = hpLowPath;

    if (boxNormalPath) CGPathRelease(boxNormalPath);
    if (boxKnockedPath) CGPathRelease(boxKnockedPath);
    if (boxBotPath) CGPathRelease(boxBotPath);
    if (skelNormalPath) CGPathRelease(skelNormalPath);
    if (skelKnockedPath) CGPathRelease(skelKnockedPath);
    if (linePath) CGPathRelease(linePath);
    if (hpBgPath) CGPathRelease(hpBgPath);
    if (hpHighPath) CGPathRelease(hpHighPath);
    if (hpMidPath) CGPathRelease(hpMidPath);
    if (hpLowPath) CGPathRelease(hpLowPath);

    if (g_ffCounterLabel) {
        int displayCount = MAX(totalEnemyCount, visibleCount);
        if (displayCount > 0) {
            NSString *cntStr = [NSString stringWithFormat:@"%d", displayCount];
            NSDictionary *cntAttrs = @{
                NSFontAttributeName: s_counterFont,
                NSForegroundColorAttributeName: [UIColor colorWithRed:1.0 green:0.25 blue:0.25 alpha:1.0],
                NSParagraphStyleAttributeName: s_centerStyle,
            };
            g_ffCounterLabel.string = [[NSAttributedString alloc] initWithString:cntStr attributes:cntAttrs];
            g_ffCounterLabel.frame = CGRectMake(width * 0.5 - 24.0, 8.0, 48.0, 22.0);
            if (g_ffCounterLabel.hidden) g_ffCounterLabel.hidden = NO;
        } else if (!g_ffCounterLabel.hidden) {
            g_ffCounterLabel.hidden = YES;
        }
    }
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

static CAShapeLayer *ds_ff_make_shape_layer(CGColorRef strokeColor,
                                            CGColorRef fillColor,
                                            CGFloat lineWidth,
                                            CGFloat scale,
                                            NSDictionary *noAnim) {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.actions = noAnim;
    layer.contentsScale = scale;
    layer.strokeColor = strokeColor;
    layer.fillColor = fillColor;
    layer.lineWidth = lineWidth;
    [g_hostedLayer addSublayer:layer];
    return layer;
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

    NSDictionary *noAnim = @{
        @"position": [NSNull null],
        @"hidden": [NSNull null],
        @"string": [NSNull null],
        @"bounds": [NSNull null],
        @"frame": [NSNull null],
        @"path": [NSNull null],
        @"backgroundColor": [NSNull null]
    };
    CGFloat scale = UIScreen.mainScreen.scale;

    g_ffLineLayer = ds_ff_make_shape_layer(
        [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:0.65].CGColor,
        NULL, 1.0, scale, noAnim);
    g_ffBoxNormalLayer = ds_ff_make_shape_layer(
        [UIColor colorWithRed:1.0 green:0.18 blue:0.18 alpha:1.0].CGColor,
        NULL, 1.5, scale, noAnim);
    g_ffBoxKnockedLayer = ds_ff_make_shape_layer(
        UIColor.orangeColor.CGColor, NULL, 1.5, scale, noAnim);
    g_ffBoxBotLayer = ds_ff_make_shape_layer(
        UIColor.cyanColor.CGColor, NULL, 1.3, scale, noAnim);

    g_ffSkeletonLayer = ds_ff_make_shape_layer(
        [UIColor colorWithWhite:1.0 alpha:0.95].CGColor,
        NULL, 1.3, scale, noAnim);
    g_ffSkeletonLayer.lineCap = kCALineCapRound;
    g_ffSkeletonLayer.lineJoin = kCALineJoinRound;
    g_ffSkeletonKnockedLayer = ds_ff_make_shape_layer(
        [UIColor colorWithRed:1.0 green:0.90 blue:0.10 alpha:1.0].CGColor,
        NULL, 1.3, scale, noAnim);
    g_ffSkeletonKnockedLayer.lineCap = kCALineCapRound;
    g_ffSkeletonKnockedLayer.lineJoin = kCALineJoinRound;

    g_ffHealthBgLayer = ds_ff_make_shape_layer(
        NULL, [UIColor colorWithWhite:0.0 alpha:0.65].CGColor, 0.0, scale, noAnim);
    g_ffHealthHighLayer = ds_ff_make_shape_layer(
        NULL, [UIColor colorWithRed:0.15 green:0.90 blue:0.30 alpha:1.0].CGColor, 0.0, scale, noAnim);
    g_ffHealthMidLayer = ds_ff_make_shape_layer(
        NULL, [UIColor colorWithRed:1.0 green:0.80 blue:0.10 alpha:1.0].CGColor, 0.0, scale, noAnim);
    g_ffHealthLowLayer = ds_ff_make_shape_layer(
        NULL, [UIColor colorWithRed:1.0 green:0.20 blue:0.20 alpha:1.0].CGColor, 0.0, scale, noAnim);
    g_ffFovCircleLayer = ds_ff_make_shape_layer(
        [UIColor colorWithRed:0.15 green:0.95 blue:0.85 alpha:0.75].CGColor,
        NULL, 1.25, scale, noAnim);

    for (int i = 0; i < kDSFFMaxPlayers; i++) {
        CATextLayer *label = [CATextLayer layer];
        label.actions = noAnim;
        label.contentsScale = scale;
        label.alignmentMode = kCAAlignmentCenter;
        label.truncationMode = kCATruncationEnd;
        label.wrapped = YES;
        label.fontSize = 10.5;
        label.font = (__bridge CFTypeRef)@"HelveticaNeue-Medium";
        label.foregroundColor = UIColor.whiteColor.CGColor;
        label.hidden = YES;
        [g_hostedLayer addSublayer:label];
        g_ffNameLabels[i] = label;

        CATextLayer *wLabel = [CATextLayer layer];
        wLabel.actions = noAnim;
        wLabel.contentsScale = scale;
        wLabel.alignmentMode = kCAAlignmentCenter;
        wLabel.truncationMode = kCATruncationEnd;
        wLabel.fontSize = 9.5;
        wLabel.font = (__bridge CFTypeRef)@"HelveticaNeue-Bold";
        wLabel.foregroundColor = UIColor.whiteColor.CGColor;
        wLabel.hidden = YES;
        [g_hostedLayer addSublayer:wLabel];
        g_ffWeaponLabels[i] = wLabel;
    }

    g_ffCounterLabel = [CATextLayer layer];
    g_ffCounterLabel.actions = noAnim;
    g_ffCounterLabel.contentsScale = scale;
    g_ffCounterLabel.alignmentMode = kCAAlignmentCenter;
    g_ffCounterLabel.fontSize = 14.0;
    g_ffCounterLabel.font = (__bridge CFTypeRef)@"HelveticaNeue-Bold";
    g_ffCounterLabel.foregroundColor = UIColor.redColor.CGColor;
    g_ffCounterLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55].CGColor;
    g_ffCounterLabel.cornerRadius = 6.0;
    g_ffCounterLabel.masksToBounds = YES;
    g_ffCounterLabel.hidden = YES;
    [g_hostedLayer addSublayer:g_ffCounterLabel];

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
        g_hostedMenuWindow.hidden = YES;
        g_hostedMenuWindow = nil;
        g_hostedMenuViewController = nil;
        g_hostedMenuContextId = 0;
        g_hostedMenuExpanded = NO;
        g_ffBoxNormalLayer = nil;
        g_ffBoxKnockedLayer = nil;
        g_ffBoxBotLayer = nil;
        g_ffSkeletonLayer = nil;
        g_ffSkeletonKnockedLayer = nil;
        g_ffLineLayer = nil;
        g_ffHealthBgLayer = nil;
        g_ffHealthHighLayer = nil;
        g_ffHealthMidLayer = nil;
        g_ffHealthLowLayer = nil;
        g_ffFovCircleLayer = nil;
        g_ffCounterLabel = nil;
        for (int i = 0; i < kDSFFMaxPlayers; i++) {
            g_ffNameLabels[i] = nil;
            g_ffWeaponLabels[i] = nil;
        }
        g_hostedContentBounds = CGRectNull;
    });
}
