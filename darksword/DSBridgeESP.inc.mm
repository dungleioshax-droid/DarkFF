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

// ============================================================================
// DarkFF Crystal — Original iOS 26 Liquid Glass UI (Floating Bottom Capsule Dock)
// ============================================================================

@interface DSGlassSwitch : UIControl
@property (nonatomic, assign) BOOL on;
@property (nonatomic, strong) UIColor *onTintColor;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end

@implementation DSGlassSwitch {
    UIView *_trackView;
    UIView *_thumbView;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, 44.0, 24.0)];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        _onTintColor = [UIColor colorWithRed:0.18 green:0.74 blue:1.00 alpha:0.92];
        _trackView = [[UIView alloc] initWithFrame:self.bounds];
        _trackView.userInteractionEnabled = NO;
        _trackView.layer.cornerRadius = 12.0;
        _trackView.layer.borderWidth = 1.0;
        [self addSubview:_trackView];

        _thumbView = [[UIView alloc] initWithFrame:CGRectMake(2.5, 2.5, 19.0, 19.0)];
        _thumbView.userInteractionEnabled = NO;
        _thumbView.backgroundColor = UIColor.whiteColor;
        _thumbView.layer.cornerRadius = 9.5;
        _thumbView.layer.shadowColor = UIColor.blackColor.CGColor;
        _thumbView.layer.shadowOpacity = 0.25f;
        _thumbView.layer.shadowRadius = 2.5f;
        _thumbView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        [self addSubview:_thumbView];

        [self dsApplyAppearanceAnimated:NO];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 0.0 || h <= 0.0) return;
    _trackView.frame = self.bounds;
    _trackView.layer.cornerRadius = h * 0.5;
    CGFloat pad = 2.5;
    CGFloat knob = MAX(12.0, h - pad * 2.0);
    CGFloat knobX = _on ? (w - knob - pad) : pad;
    _thumbView.frame = CGRectMake(knobX, pad, knob, knob);
    _thumbView.layer.cornerRadius = knob * 0.5;
}

- (void)setOn:(BOOL)on {
    [self setOn:on animated:NO];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    if (_on == on) {
        [self dsApplyAppearanceAnimated:NO];
        return;
    }
    _on = on;
    [self dsApplyAppearanceAnimated:animated];
}

- (void)dsApplyAppearanceAnimated:(BOOL)animated {
    void (^updates)(void) = ^{
        CGFloat w = CGRectGetWidth(self.bounds);
        CGFloat h = CGRectGetHeight(self.bounds);
        if (w <= 0.0) w = 44.0;
        if (h <= 0.0) h = 24.0;
        CGFloat pad = 2.5;
        CGFloat knob = MAX(12.0, h - pad * 2.0);
        CGFloat knobX = self->_on ? (w - knob - pad) : pad;
        self->_thumbView.frame = CGRectMake(knobX, pad, knob, knob);
        self->_thumbView.layer.cornerRadius = knob * 0.5;
        if (self->_on) {
            self->_trackView.backgroundColor = self->_onTintColor;
            self->_trackView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
        } else {
            self->_trackView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
            self->_trackView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.38].CGColor;
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.28
                              delay:0.0
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:updates
                         completion:nil];
    } else {
        updates();
    }
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    (void)touch; (void)event;
    [UIView animateWithDuration:0.12
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformMakeScale(0.92, 0.92);
    } completion:nil];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    (void)event;
    CGPoint pt = [touch locationInView:self];
    if (CGRectContainsPoint(CGRectInset(self.bounds, -12.0, -12.0), pt)) {
        [self setOn:!_on animated:YES];
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
    [UIView animateWithDuration:0.22
                          delay:0.0
         usingSpringWithDamping:0.72
          initialSpringVelocity:0.3
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    (void)event;
    [UIView animateWithDuration:0.18 animations:^{
        self.transform = CGAffineTransformIdentity;
    }];
}
@end

@interface DSGlassSlider : UISlider
- (void)dsSetAccentColor:(UIColor *)accent;
@end

@implementation DSGlassSlider
+ (UIImage *)dsTrackImageWithColor:(UIColor *)color {
    CGSize size = CGSizeMake(12.0, 5.0);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height)
                                                        cornerRadius:2.5];
        [color setFill];
        [path fill];
    }];
    return [img resizableImageWithCapInsets:UIEdgeInsetsMake(0, 4, 0, 4)];
}

+ (UIImage *)dsThumbImageWithColor:(UIColor *)color {
    CGSize size = CGSizeMake(18.0, 18.0);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGContextSetFillColorWithColor(cg, color.CGColor);
        CGContextFillEllipseInRect(cg, CGRectMake(1.0, 1.0, 16.0, 16.0));
        CGContextSetFillColorWithColor(cg, UIColor.whiteColor.CGColor);
        CGContextFillEllipseInRect(cg, CGRectMake(3.5, 3.5, 11.0, 11.0));
    }];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        static UIImage *maxTrack = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            maxTrack = [DSGlassSlider dsTrackImageWithColor:[UIColor colorWithWhite:1.0 alpha:0.22]];
        });
        [self setMaximumTrackImage:maxTrack forState:UIControlStateNormal];
        [self dsSetAccentColor:[UIColor colorWithRed:0.22 green:0.78 blue:1.0 alpha:0.95]];
    }
    return self;
}

- (void)dsSetAccentColor:(UIColor *)accent {
    UIColor *c = accent ?: [UIColor colorWithRed:0.22 green:0.78 blue:1.0 alpha:0.95];
    [self setMinimumTrackImage:[DSGlassSlider dsTrackImageWithColor:c] forState:UIControlStateNormal];
    [self setThumbImage:[DSGlassSlider dsThumbImageWithColor:c] forState:UIControlStateNormal];
}

- (CGRect)trackRectForBounds:(CGRect)bounds {
    CGRect r = [super trackRectForBounds:bounds];
    r.size.height = 5.0;
    r.origin.y = (CGRectGetHeight(bounds) - 5.0) * 0.5;
    return r;
}
@end

@interface DSGlassButton : UIButton
@end

@implementation DSGlassButton
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:highlighted ? 0.11 : 0.24
                          delay:0.0
         usingSpringWithDamping:0.74
          initialSpringVelocity:0.32
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.93, 0.93)
                                     : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.80 : 1.0;
    } completion:nil];
}
@end

// Clean Crystal Liquid Glass Card with SF Symbol Header
@interface DSCrystalCardView : UIView
@property (nonatomic, strong, readonly) UIImageView *iconView;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbolName;
@end

@implementation DSCrystalCardView
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbolName {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.09];
        self.layer.cornerRadius = 16.0;
        self.layer.borderWidth = 0.85;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
        self.clipsToBounds = YES;

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.tintColor = [UIColor colorWithRed:0.46 green:0.86 blue:1.0 alpha:0.95];
        UIImage *sym = [UIImage systemImageNamed:symbolName];
        if (sym) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration
                configurationWithPointSize:11.0 weight:UIImageSymbolWeightSemibold];
            _iconView.image = [[sym imageByApplyingSymbolConfiguration:cfg]
                imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = title;
        _titleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.94];
        _titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _iconView.frame = CGRectMake(10.0, 8.0, 16.0, 16.0);
    _titleLabel.frame = CGRectMake(29.0, 7.5, MAX(0.0, CGRectGetWidth(self.bounds) - 38.0), 17.0);
}
@end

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
    UIView *_panelGlassView;
    UIVisualEffectView *_blurView;
    CAGradientLayer *_auroraTintLayer;
    CAGradientLayer *_specularTopLayer;

    // Minimal Header (draggable)
    UIView *_headerView;
    UIView *_brandPill;
    UIView *_liveDot;
    UILabel *_brandLabel;
    UILabel *_headerStatusLabel;
    DSGlassButton *_quickStreamerButton;
    DSGlassButton *_closeButton;

    // Page Viewport (3 pages: 0 = ESP, 1 = Aimbot, 2 = System)
    UIView *_pageViewport;
    NSArray<UIView *> *_pages;
    NSInteger _activeTab;

    // Floating Bottom Liquid Glass Capsule Tab Bar (iOS 26 style)
    UIView *_bottomDock;
    UIView *_dockLens;
    CAGradientLayer *_dockLensGradient;
    NSArray<DSGlassButton *> *_dockButtons;

    // Floating toggle button
    DSGlassButton *_toggleButton;
    UIVisualEffectView *_toggleBlurView;

    // ---- Page 0: ESP (4 symmetrical rows left + 4 symmetrical rows right) ----
    DSCrystalCardView *_espLeftCard;
    DSCrystalCardView *_espRightCard;
    NSArray<UILabel *> *_espLeftLabels;
    NSArray<DSGlassSwitch *> *_espLeftSwitches;
    NSArray<UIView *> *_espLeftDividers;
    NSArray<UILabel *> *_espRightLabels;
    NSArray<DSGlassSwitch *> *_espRightSwitches;
    NSArray<UIView *> *_espRightDividers;

    DSGlassSwitch *_espSwitch;
    DSGlassSwitch *_boxSwitch;
    DSGlassSwitch *_lineSwitch;
    DSGlassSwitch *_skeletonSwitch;
    DSGlassSwitch *_healthSwitch;
    DSGlassSwitch *_nameDistSwitch;
    DSGlassSwitch *_weaponSwitch;
    DSGlassSwitch *_botsSwitch;

    // ---- Page 1: Aimbot ----
    DSCrystalCardView *_aimLeftCard;
    DSCrystalCardView *_aimRightCard;
    UILabel *_aimbotLabel;
    DSGlassSwitch *_aimbotSwitch;
    UIView *_aimRowDivider;
    UILabel *_showFovLabel;
    DSGlassSwitch *_showFovSwitch;
    UILabel *_presetCaptionLabel;
    UIView *_presetTrack;
    NSArray<DSGlassButton *> *_presetButtons;
    NSInteger _selectedPresetIdx;

    UILabel *_speedTitleLabel;
    UILabel *_speedValueLabel;
    DSGlassSlider *_speedSlider;
    UILabel *_fovTitleLabel;
    UILabel *_fovValueLabel;
    DSGlassSlider *_fovSlider;
    UILabel *_headTitleLabel;
    UILabel *_headValueLabel;
    DSGlassSlider *_headRateSlider;

    // ---- Page 2: Setting (Streamer Mode + Reset + Menu Color Theme Picker) ----
    DSCrystalCardView *_sysLeftCard;
    DSCrystalCardView *_sysRightCard;
    UILabel *_streamerLabel;
    DSGlassSwitch *_streamerSwitch;
    UIView *_sysDivider;
    UILabel *_streamerHintLabel;
    DSGlassButton *_resetButton;
    NSArray<DSGlassButton *> *_themeButtons;
    NSArray<UIView *> *_themeDots;
    NSInteger _activeThemeIdx;
    UIColor *_currentAccentColor;

    // Anchors & orientation state
    CGPoint _buttonAnchorUnit;
    CGPoint _panelAnchorUnit;
    CGPoint _dragStartAnchor;
    BOOL _hasButtonAnchor;
    BOOL _hasPanelAnchor;
    BOOL _hasAppliedOrientation;
    BOOL _panelVisible;
    int _appliedOrientation;
    CGRect _appliedWindowBounds;
}

- (UIImage *)dsSymbol:(NSString *)name size:(CGFloat)pt weight:(UIImageSymbolWeight)weight {
    UIImage *img = [UIImage systemImageNamed:name];
    if (!img) return nil;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
    return [img imageByApplyingSymbolConfiguration:cfg];
}

- (DSGlassButton *)dsMakeCircleGlassButton:(NSString *)symbolName action:(SEL)action {
    DSGlassButton *btn = [DSGlassButton buttonWithType:UIButtonTypeCustom];
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.13];
    btn.layer.cornerRadius = 14.0;
    btn.layer.masksToBounds = YES;
    btn.layer.borderWidth = 0.85;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.34].CGColor;
    btn.tintColor = UIColor.whiteColor;
    UIImage *img = [self dsSymbol:symbolName size:12.0 weight:UIImageSymbolWeightSemibold];
    if (img) {
        [btn setImage:[img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
             forState:UIControlStateNormal];
    }
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (DSGlassButton *)dsMakeGlassActionButton:(NSString *)title tint:(UIColor *)tint action:(SEL)action {
    DSGlassButton *btn = [DSGlassButton buttonWithType:UIButtonTypeCustom];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    btn.backgroundColor = tint ?: [UIColor colorWithWhite:1.0 alpha:0.13];
    btn.layer.cornerRadius = 11.0;
    btn.layer.masksToBounds = YES;
    btn.layer.borderWidth = 0.85;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.32].CGColor;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UILabel *)dsMakeRowLabel:(NSString *)text inView:(UIView *)parent {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.textColor = [UIColor colorWithWhite:1.0 alpha:0.94];
    label.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.82;
    [parent addSubview:label];
    return label;
}

- (DSGlassSwitch *)dsMakeRowSwitch:(SEL)action inView:(UIView *)parent {
    DSGlassSwitch *sw = [[DSGlassSwitch alloc] initWithFrame:CGRectZero];
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [parent addSubview:sw];
    return sw;
}

- (UIView *)dsMakeDividerInView:(UIView *)parent {
    UIView *div = [[UIView alloc] initWithFrame:CGRectZero];
    div.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.13];
    [parent addSubview:div];
    return div;
}

- (void)loadView {
    self.view = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.view.opaque = NO;
    self.view.backgroundColor = UIColor.clearColor;

    _contentView = [[UIView alloc] initWithFrame:self.view.bounds];
    _contentView.opaque = NO;
    _contentView.backgroundColor = UIColor.clearColor;
    [self.view addSubview:_contentView];

    // Shadow shell
    _panelView = [[UIView alloc] initWithFrame:CGRectZero];
    _panelView.backgroundColor = UIColor.clearColor;
    _panelView.layer.shadowColor = UIColor.blackColor.CGColor;
    _panelView.layer.shadowOpacity = 0.34f;
    _panelView.layer.shadowRadius = 22.0f;
    _panelView.layer.shadowOffset = CGSizeMake(0.0, 10.0);
    [_contentView addSubview:_panelView];

    // Bright Crystal Liquid Glass surface
    _panelGlassView = [[UIView alloc] initWithFrame:CGRectZero];
    _panelGlassView.backgroundColor = [UIColor colorWithRed:0.12 green:0.16 blue:0.26 alpha:0.22];
    _panelGlassView.layer.cornerRadius = 24.0;
    _panelGlassView.layer.masksToBounds = YES;
    _panelGlassView.layer.borderWidth = 1.1;
    _panelGlassView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.44].CGColor;
    [_panelView addSubview:_panelGlassView];

    _blurView = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _blurView.userInteractionEnabled = NO;
    [_panelGlassView addSubview:_blurView];

    // Soft crystal aurora refraction tint (bright, airy, sapphire-ice)
    _auroraTintLayer = [CAGradientLayer layer];
    _auroraTintLayer.colors = @[
        (id)[UIColor colorWithRed:0.35 green:0.74 blue:1.00 alpha:0.18].CGColor,
        (id)[UIColor colorWithRed:0.52 green:0.46 blue:0.98 alpha:0.14].CGColor,
        (id)[UIColor colorWithRed:0.24 green:0.78 blue:0.92 alpha:0.18].CGColor
    ];
    _auroraTintLayer.startPoint = CGPointMake(0.0, 0.0);
    _auroraTintLayer.endPoint = CGPointMake(1.0, 1.0);
    [_panelGlassView.layer addSublayer:_auroraTintLayer];

    // Crisp specular crystal top sheen
    _specularTopLayer = [CAGradientLayer layer];
    _specularTopLayer.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.26].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.06].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
    ];
    _specularTopLayer.locations = @[@0.0, @0.16, @0.38];
    _specularTopLayer.startPoint = CGPointMake(0.5, 0.0);
    _specularTopLayer.endPoint = CGPointMake(0.5, 1.0);
    [_panelGlassView.layer addSublayer:_specularTopLayer];

    // ---- Minimal Draggable Header ----
    _headerView = [[UIView alloc] initWithFrame:CGRectZero];
    _headerView.backgroundColor = UIColor.clearColor;
    UIPanGestureRecognizer *headerPan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(dsMenuPanelPanned:)];
    [_headerView addGestureRecognizer:headerPan];
    [_panelGlassView addSubview:_headerView];

    _brandPill = [[UIView alloc] initWithFrame:CGRectZero];
    _brandPill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    _brandPill.layer.cornerRadius = 13.0;
    _brandPill.layer.borderWidth = 0.85;
    _brandPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.32].CGColor;
    [_headerView addSubview:_brandPill];

    _liveDot = [[UIView alloc] initWithFrame:CGRectZero];
    _liveDot.backgroundColor = [UIColor colorWithRed:0.25 green:0.94 blue:0.65 alpha:1.0];
    _liveDot.layer.cornerRadius = 3.5;
    [_brandPill addSubview:_liveDot];

    _brandLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _brandLabel.text = @"DarkFF";
    _brandLabel.textColor = UIColor.whiteColor;
    _brandLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [_brandPill addSubview:_brandLabel];

    _headerStatusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerStatusLabel.text = @"External HUD";
    _headerStatusLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.74];
    _headerStatusLabel.font = [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightMedium];
    _headerStatusLabel.adjustsFontSizeToFitWidth = YES;
    _headerStatusLabel.minimumScaleFactor = 0.72;
    [_headerView addSubview:_headerStatusLabel];

    _quickStreamerButton = [self dsMakeCircleGlassButton:@"eye.slash.fill"
                                                  action:@selector(dsQuickStreamerTapped:)];
    [_headerView addSubview:_quickStreamerButton];

    _closeButton = [self dsMakeCircleGlassButton:@"xmark" action:@selector(dsCloseTapped:)];
    [_headerView addSubview:_closeButton];

    // ---- Page Viewport (3 Pages) ----
    _pageViewport = [[UIView alloc] initWithFrame:CGRectZero];
    _pageViewport.backgroundColor = UIColor.clearColor;
    _pageViewport.clipsToBounds = YES;
    [_panelGlassView addSubview:_pageViewport];

    NSMutableArray<UIView *> *pages = [NSMutableArray arrayWithCapacity:3];
    for (NSInteger i = 0; i < 3; i++) {
        UIView *p = [[UIView alloc] initWithFrame:CGRectZero];
        p.backgroundColor = UIColor.clearColor;
        p.hidden = (i != 0);
        p.alpha = (i == 0) ? 1.0 : 0.0;
        [_pageViewport addSubview:p];
        [pages addObject:p];
    }
    _pages = pages;

    // ======== Page 0: ESP (Clean 4 + 4 Symmetrical Crystal Cards) ========
    UIView *p0 = _pages[0];
    _espLeftCard = [[DSCrystalCardView alloc] initWithTitle:@"Visuals" symbol:@"eye.fill"];
    [p0 addSubview:_espLeftCard];
    _espRightCard = [[DSCrystalCardView alloc] initWithTitle:@"Details" symbol:@"sparkles"];
    [p0 addSubview:_espRightCard];

    UILabel *lEsp = [self dsMakeRowLabel:@"Enable ESP" inView:_espLeftCard];
    _espSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espLeftCard];
    UILabel *lBox = [self dsMakeRowLabel:@"Box ESP" inView:_espLeftCard];
    _boxSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espLeftCard];
    UILabel *lLine = [self dsMakeRowLabel:@"Line ESP" inView:_espLeftCard];
    _lineSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espLeftCard];
    UILabel *lSkel = [self dsMakeRowLabel:@"Bone ESP" inView:_espLeftCard];
    _skeletonSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espLeftCard];
    _espLeftLabels = @[lEsp, lBox, lLine, lSkel];
    _espLeftSwitches = @[_espSwitch, _boxSwitch, _lineSwitch, _skeletonSwitch];
    NSMutableArray<UIView *> *lDivs = [NSMutableArray array];
    for (NSUInteger i = 0; i + 1 < _espLeftLabels.count; i++) {
        [lDivs addObject:[self dsMakeDividerInView:_espLeftCard]];
    }
    _espLeftDividers = lDivs;

    UILabel *lHp = [self dsMakeRowLabel:@"Health Bar" inView:_espRightCard];
    _healthSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espRightCard];
    UILabel *lName = [self dsMakeRowLabel:@"Name & Dist" inView:_espRightCard];
    _nameDistSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espRightCard];
    UILabel *lWeap = [self dsMakeRowLabel:@"Weapon ESP" inView:_espRightCard];
    _weaponSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espRightCard];
    UILabel *lBots = [self dsMakeRowLabel:@"Show Bots" inView:_espRightCard];
    _botsSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_espRightCard];
    _espRightLabels = @[lHp, lName, lWeap, lBots];
    _espRightSwitches = @[_healthSwitch, _nameDistSwitch, _weaponSwitch, _botsSwitch];
    NSMutableArray<UIView *> *rDivs = [NSMutableArray array];
    for (NSUInteger i = 0; i + 1 < _espRightLabels.count; i++) {
        [rDivs addObject:[self dsMakeDividerInView:_espRightCard]];
    }
    _espRightDividers = rDivs;

    // ======== Page 1: Aimbot ========
    UIView *p1 = _pages[1];
    _aimLeftCard = [[DSCrystalCardView alloc] initWithTitle:@"Controls" symbol:@"scope"];
    [p1 addSubview:_aimLeftCard];
    _aimRightCard = [[DSCrystalCardView alloc] initWithTitle:@"Tuning" symbol:@"slider.horizontal.3"];
    [p1 addSubview:_aimRightCard];

    _aimbotLabel = [self dsMakeRowLabel:@"Enable Aimbot" inView:_aimLeftCard];
    _aimbotSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_aimLeftCard];
    _aimRowDivider = [self dsMakeDividerInView:_aimLeftCard];
    _showFovLabel = [self dsMakeRowLabel:@"Show FOV" inView:_aimLeftCard];
    _showFovSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_aimLeftCard];

    _presetCaptionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _presetCaptionLabel.text = @"Quick Preset";
    _presetCaptionLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.68];
    _presetCaptionLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
    [_aimLeftCard addSubview:_presetCaptionLabel];

    _presetTrack = [[UIView alloc] initWithFrame:CGRectZero];
    _presetTrack.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    _presetTrack.layer.cornerRadius = 10.0;
    _presetTrack.layer.borderWidth = 0.8;
    _presetTrack.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
    [_aimLeftCard addSubview:_presetTrack];

    NSArray<NSString *> *presetTitles = @[@"Low", @"Mid", @"High"];
    NSMutableArray<DSGlassButton *> *pBtns = [NSMutableArray arrayWithCapacity:3];
    for (NSUInteger i = 0; i < presetTitles.count; i++) {
        DSGlassButton *b = [DSGlassButton buttonWithType:UIButtonTypeCustom];
        b.tag = (NSInteger)i;
        [b setTitle:presetTitles[i] forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        b.layer.cornerRadius = 8.0;
        b.layer.masksToBounds = YES;
        [b addTarget:self action:@selector(dsPresetTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_presetTrack addSubview:b];
        [pBtns addObject:b];
    }
    _presetButtons = pBtns;
    _selectedPresetIdx = -1;

    _speedTitleLabel = [self dsMakeRowLabel:@"Aim Speed" inView:_aimRightCard];
    _speedValueLabel = [self dsMakeRowLabel:@"35%" inView:_aimRightCard];
    _speedValueLabel.textAlignment = NSTextAlignmentRight;
    _speedValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _speedSlider = [[DSGlassSlider alloc] initWithFrame:CGRectZero];
    _speedSlider.minimumValue = 0.15f;
    _speedSlider.maximumValue = 1.00f;
    _speedSlider.value = 0.35f;
    [_speedSlider addTarget:self action:@selector(dsSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_aimRightCard addSubview:_speedSlider];

    _fovTitleLabel = [self dsMakeRowLabel:@"FOV Circle" inView:_aimRightCard];
    _fovValueLabel = [self dsMakeRowLabel:@"85" inView:_aimRightCard];
    _fovValueLabel.textAlignment = NSTextAlignmentRight;
    _fovValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _fovSlider = [[DSGlassSlider alloc] initWithFrame:CGRectZero];
    _fovSlider.minimumValue = 40.0f;
    _fovSlider.maximumValue = 280.0f;
    _fovSlider.value = 85.0f;
    [_fovSlider addTarget:self action:@selector(dsSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_aimRightCard addSubview:_fovSlider];

    _headTitleLabel = [self dsMakeRowLabel:@"Head Rate" inView:_aimRightCard];
    _headValueLabel = [self dsMakeRowLabel:@"40%" inView:_aimRightCard];
    _headValueLabel.textAlignment = NSTextAlignmentRight;
    _headValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _headRateSlider = [[DSGlassSlider alloc] initWithFrame:CGRectZero];
    _headRateSlider.minimumValue = 0.0f;
    _headRateSlider.maximumValue = 100.0f;
    _headRateSlider.value = 40.0f;
    [_headRateSlider addTarget:self action:@selector(dsSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_aimRightCard addSubview:_headRateSlider];

    // ======== Page 2: Setting (Privacy + Menu Color Themes) ========
    UIView *p2 = _pages[2];
    _sysLeftCard = [[DSCrystalCardView alloc] initWithTitle:@"Settings" symbol:@"gearshape.fill"];
    [p2 addSubview:_sysLeftCard];
    _sysRightCard = [[DSCrystalCardView alloc] initWithTitle:@"Menu Color" symbol:@"paintpalette.fill"];
    [p2 addSubview:_sysRightCard];

    _streamerLabel = [self dsMakeRowLabel:@"Streamer Mode" inView:_sysLeftCard];
    _streamerSwitch = [self dsMakeRowSwitch:@selector(dsSettingChanged:) inView:_sysLeftCard];
    _streamerSwitch.onTintColor = [UIColor colorWithRed:1.0 green:0.72 blue:0.18 alpha:0.95];
    _sysDivider = [self dsMakeDividerInView:_sysLeftCard];

    _streamerHintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _streamerHintLabel.text = @"Hide overlay & menu during screen recording or screenshots.";
    _streamerHintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.68];
    _streamerHintLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightRegular];
    _streamerHintLabel.numberOfLines = 3;
    [_sysLeftCard addSubview:_streamerHintLabel];

    _resetButton = [self dsMakeGlassActionButton:@"Reset All Settings"
                                            tint:[UIColor colorWithRed:0.98 green:0.38 blue:0.48 alpha:0.30]
                                          action:@selector(dsResetTapped:)];
    [_sysLeftCard addSubview:_resetButton];

    NSArray<NSString *> *themeNames = @[@"Crystal", @"Sakura", @"Emerald", @"Sunset", @"Violet", @"Frost"];
    NSArray<UIColor *> *themePreviewColors = @[
        [UIColor colorWithRed:0.18 green:0.74 blue:1.00 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.42 blue:0.72 alpha:1.0],
        [UIColor colorWithRed:0.00 green:0.88 blue:0.68 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.62 blue:0.24 alpha:1.0],
        [UIColor colorWithRed:0.64 green:0.40 blue:1.00 alpha:1.0],
        [UIColor colorWithRed:0.86 green:0.92 blue:1.00 alpha:1.0]
    ];
    NSMutableArray<DSGlassButton *> *tBtns = [NSMutableArray arrayWithCapacity:themeNames.count];
    NSMutableArray<UIView *> *tDots = [NSMutableArray arrayWithCapacity:themeNames.count];
    for (NSUInteger i = 0; i < themeNames.count; i++) {
        DSGlassButton *tb = [DSGlassButton buttonWithType:UIButtonTypeCustom];
        tb.tag = (NSInteger)i;
        tb.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        tb.layer.cornerRadius = 10.0;
        tb.layer.masksToBounds = YES;
        tb.layer.borderWidth = 0.85;
        tb.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
        [tb setTitle:themeNames[i] forState:UIControlStateNormal];
        [tb setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        tb.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        tb.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        tb.titleEdgeInsets = UIEdgeInsetsMake(0.0, 26.0, 0.0, 4.0);
        [tb addTarget:self action:@selector(dsThemeButtonTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIView *dot = [[UIView alloc] initWithFrame:CGRectZero];
        dot.userInteractionEnabled = NO;
        dot.backgroundColor = themePreviewColors[i];
        dot.layer.cornerRadius = 6.0;
        dot.layer.borderWidth = 1.0;
        dot.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
        [tb addSubview:dot];

        [_sysRightCard addSubview:tb];
        [tBtns addObject:tb];
        [tDots addObject:dot];
    }
    _themeButtons = tBtns;
    _themeDots = tDots;

    // ---- Top Liquid Glass Capsule Tab Bar ----
    _bottomDock = [[UIView alloc] initWithFrame:CGRectZero];
    _bottomDock.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
    _bottomDock.layer.cornerRadius = 16.0;
    _bottomDock.layer.borderWidth = 0.95;
    _bottomDock.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.36].CGColor;
    _bottomDock.clipsToBounds = YES;
    [_panelGlassView addSubview:_bottomDock];

    _dockLens = [[UIView alloc] initWithFrame:CGRectZero];
    _dockLens.layer.cornerRadius = 13.0;
    _dockLens.layer.masksToBounds = YES;
    _dockLens.layer.borderWidth = 1.0;
    _dockLens.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
    _dockLensGradient = [CAGradientLayer layer];
    _dockLensGradient.colors = @[
        (id)[UIColor colorWithRed:0.32 green:0.78 blue:1.00 alpha:0.55].CGColor,
        (id)[UIColor colorWithRed:0.46 green:0.56 blue:1.00 alpha:0.42].CGColor
    ];
    _dockLensGradient.startPoint = CGPointMake(0.0, 0.0);
    _dockLensGradient.endPoint = CGPointMake(1.0, 1.0);
    [_dockLens.layer addSublayer:_dockLensGradient];
    [_bottomDock addSubview:_dockLens];

    NSArray<NSString *> *tabNames = @[@" ESP", @" Aimbot", @" Setting"];
    NSArray<NSString *> *tabIcons = @[@"eye.fill", @"scope", @"gearshape.fill"];
    NSMutableArray<DSGlassButton *> *dBtns = [NSMutableArray arrayWithCapacity:3];
    for (NSUInteger i = 0; i < 3; i++) {
        DSGlassButton *b = [DSGlassButton buttonWithType:UIButtonTypeCustom];
        b.tag = (NSInteger)i;
        b.backgroundColor = UIColor.clearColor;
        b.tintColor = UIColor.whiteColor;
        [b setTitle:tabNames[i] forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        UIImage *icon = [self dsSymbol:tabIcons[i] size:12.0 weight:UIImageSymbolWeightSemibold];
        if (icon) {
            [b setImage:[icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
               forState:UIControlStateNormal];
        }
        [b addTarget:self action:@selector(dsDockTabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_bottomDock addSubview:b];
        [dBtns addObject:b];
    }
    _dockButtons = dBtns;

    // ---- Floating Crystal Toggle Button ----
    _toggleButton = [DSGlassButton buttonWithType:UIButtonTypeCustom];
    _toggleButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.20 blue:0.32 alpha:0.36];
    _toggleButton.tintColor = UIColor.whiteColor;
    _toggleButton.layer.cornerRadius = 10.0;
    _toggleButton.layer.masksToBounds = YES;
    _toggleButton.layer.borderWidth = 1.05;
    _toggleButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    _toggleBlurView = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _toggleBlurView.userInteractionEnabled = NO;
    _toggleBlurView.frame = CGRectMake(0, 0, kDSHostedMenuButtonSize, kDSHostedMenuButtonSize);
    [_toggleButton insertSubview:_toggleBlurView atIndex:0];
    UIImage *image = ds_hosted_menu_toggle_image();
    if (image) {
        [_toggleButton setImage:[image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                       forState:UIControlStateNormal];
        if (_toggleButton.imageView) {
            [_toggleButton bringSubviewToFront:_toggleButton.imageView];
        }
    } else {
        [_toggleButton setTitle:@"FF" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        _toggleButton.titleLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightBold];
    }
    [_toggleButton addTarget:self action:@selector(dsToggleTapped:)
            forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *menuPan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(dsMenuButtonPanned:)];
    [_toggleButton addGestureRecognizer:menuPan];
    [_contentView addSubview:_toggleButton];

    // Restore persisted settings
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
    _streamerSwitch.on = loadBoolDefault(kDSFFStreamerModeKey, NO);

    id storedFov = [defaults objectForKey:kDSFFSilentFovKey];
    float fovVal = storedFov ? [storedFov floatValue] : 85.0f;
    if (!isfinite(fovVal) || fovVal < 40.0f || fovVal > 280.0f) fovVal = 85.0f;
    _fovSlider.value = fovVal;

    id storedSpeed = [defaults objectForKey:kDSFFAimSpeedKey];
    float speedVal = storedSpeed ? [storedSpeed floatValue] : 0.35f;
    if (!isfinite(speedVal) || speedVal < 0.15f || speedVal > 1.00f) speedVal = 0.35f;
    _speedSlider.value = speedVal;

    id storedHeadRate = [defaults objectForKey:kDSFFHeadRateKey];
    float headRateVal = storedHeadRate ? [storedHeadRate floatValue] : 40.0f;
    if (!isfinite(headRateVal) || headRateVal < 0.0f || headRateVal > 100.0f) headRateVal = 40.0f;
    _headRateSlider.value = headRateVal;

    id storedAnchorX = [defaults objectForKey:kDSFFMenuAnchorXKey];
    id storedAnchorY = [defaults objectForKey:kDSFFMenuAnchorYKey];
    if (storedAnchorX && storedAnchorY) {
        CGFloat x = (CGFloat)[storedAnchorX doubleValue];
        CGFloat y = (CGFloat)[storedAnchorY doubleValue];
        if (isfinite(x) && isfinite(y) && x >= 0.0 && x <= 1.0 && y >= 0.0 && y <= 1.0) {
            _buttonAnchorUnit = CGPointMake(x, y);
            _hasButtonAnchor = YES;
        }
    }
    id storedPanelX = [defaults objectForKey:kDSFFMenuPanelXKey];
    id storedPanelY = [defaults objectForKey:kDSFFMenuPanelYKey];
    if (storedPanelX && storedPanelY) {
        CGFloat x = (CGFloat)[storedPanelX doubleValue];
        CGFloat y = (CGFloat)[storedPanelY doubleValue];
        if (isfinite(x) && isfinite(y) && x >= 0.0 && x <= 1.0 && y >= 0.0 && y <= 1.0) {
            _panelAnchorUnit = CGPointMake(x, y);
            _hasPanelAnchor = YES;
        }
    }

    _activeTab = 0;
    _panelVisible = NO;
    _panelView.hidden = YES;
    NSInteger savedTheme = [defaults integerForKey:kDSFFMenuThemeKey];
    if (savedTheme < 0 || savedTheme >= 6) savedTheme = 0;
    [self dsApplyThemeIndex:savedTheme animated:NO];
    [self dsSyncSettingsToReader];
    [self dsSetExpanded:g_hostedMenuExpanded];
    [self dsApplyOrientation];
}

- (void)dsApplyThemeIndex:(NSInteger)themeIdx animated:(BOOL)animated {
    themeIdx = MIN(MAX(themeIdx, 0), 5);
    _activeThemeIdx = themeIdx;
    [[NSUserDefaults standardUserDefaults] setInteger:themeIdx forKey:kDSFFMenuThemeKey];

    UIColor *accent = nil;
    UIColor *secondary = nil;
    UIColor *bgTintA = nil;
    UIColor *bgTintB = nil;
    UIColor *bgTintC = nil;
    switch (themeIdx) {
        case 1: // Sakura Pink
            accent    = [UIColor colorWithRed:1.00 green:0.42 blue:0.72 alpha:0.95];
            secondary = [UIColor colorWithRed:0.74 green:0.42 blue:1.00 alpha:0.95];
            bgTintA   = [UIColor colorWithRed:0.98 green:0.44 blue:0.74 alpha:0.20];
            bgTintB   = [UIColor colorWithRed:0.66 green:0.38 blue:0.94 alpha:0.16];
            bgTintC   = [UIColor colorWithRed:0.96 green:0.54 blue:0.66 alpha:0.18];
            break;
        case 2: // Emerald Mint
            accent    = [UIColor colorWithRed:0.00 green:0.88 blue:0.68 alpha:0.95];
            secondary = [UIColor colorWithRed:0.06 green:0.72 blue:0.98 alpha:0.95];
            bgTintA   = [UIColor colorWithRed:0.06 green:0.82 blue:0.68 alpha:0.18];
            bgTintB   = [UIColor colorWithRed:0.10 green:0.58 blue:0.88 alpha:0.15];
            bgTintC   = [UIColor colorWithRed:0.04 green:0.78 blue:0.72 alpha:0.18];
            break;
        case 3: // Sunset Gold
            accent    = [UIColor colorWithRed:1.00 green:0.62 blue:0.24 alpha:0.95];
            secondary = [UIColor colorWithRed:0.98 green:0.38 blue:0.52 alpha:0.95];
            bgTintA   = [UIColor colorWithRed:1.00 green:0.62 blue:0.26 alpha:0.20];
            bgTintB   = [UIColor colorWithRed:0.94 green:0.38 blue:0.52 alpha:0.16];
            bgTintC   = [UIColor colorWithRed:0.98 green:0.56 blue:0.34 alpha:0.18];
            break;
        case 4: // Violet Neon
            accent    = [UIColor colorWithRed:0.64 green:0.42 blue:1.00 alpha:0.95];
            secondary = [UIColor colorWithRed:0.34 green:0.64 blue:1.00 alpha:0.95];
            bgTintA   = [UIColor colorWithRed:0.62 green:0.38 blue:1.00 alpha:0.20];
            bgTintB   = [UIColor colorWithRed:0.32 green:0.48 blue:0.98 alpha:0.16];
            bgTintC   = [UIColor colorWithRed:0.72 green:0.42 blue:0.96 alpha:0.18];
            break;
        case 5: // Pure Frost
            accent    = [UIColor colorWithRed:0.82 green:0.90 blue:1.00 alpha:0.95];
            secondary = [UIColor colorWithRed:0.64 green:0.76 blue:0.90 alpha:0.95];
            bgTintA   = [UIColor colorWithWhite:1.0 alpha:0.16];
            bgTintB   = [UIColor colorWithRed:0.82 green:0.88 blue:0.96 alpha:0.12];
            bgTintC   = [UIColor colorWithWhite:1.0 alpha:0.16];
            break;
        case 0:
        default: // Crystal Blue
            accent    = [UIColor colorWithRed:0.18 green:0.74 blue:1.00 alpha:0.95];
            secondary = [UIColor colorWithRed:0.44 green:0.54 blue:1.00 alpha:0.95];
            bgTintA   = [UIColor colorWithRed:0.35 green:0.74 blue:1.00 alpha:0.18];
            bgTintB   = [UIColor colorWithRed:0.52 green:0.46 blue:0.98 alpha:0.14];
            bgTintC   = [UIColor colorWithRed:0.24 green:0.78 blue:0.92 alpha:0.18];
            break;
    }
    _currentAccentColor = accent;

    void (^apply)(void) = ^{
        self->_auroraTintLayer.colors = @[
            (id)bgTintA.CGColor, (id)bgTintB.CGColor, (id)bgTintC.CGColor
        ];
        self->_dockLensGradient.colors = @[
            (id)[accent colorWithAlphaComponent:0.56].CGColor,
            (id)[secondary colorWithAlphaComponent:0.42].CGColor
        ];
        NSArray<DSGlassSwitch *> *switches = @[
            self->_espSwitch, self->_boxSwitch, self->_lineSwitch, self->_skeletonSwitch,
            self->_healthSwitch, self->_nameDistSwitch, self->_weaponSwitch, self->_botsSwitch,
            self->_aimbotSwitch, self->_showFovSwitch
        ];
        for (DSGlassSwitch *sw in switches) {
            sw.onTintColor = accent;
            [sw setOn:sw.on animated:NO];
        }
        [self->_speedSlider dsSetAccentColor:accent];
        [self->_fovSlider dsSetAccentColor:accent];
        [self->_headRateSlider dsSetAccentColor:accent];
        NSArray<DSCrystalCardView *> *cards = @[
            self->_espLeftCard, self->_espRightCard,
            self->_aimLeftCard, self->_aimRightCard,
            self->_sysLeftCard, self->_sysRightCard
        ];
        for (DSCrystalCardView *card in cards) {
            card.iconView.tintColor = accent;
        }
        for (NSUInteger i = 0; i < self->_themeButtons.count; i++) {
            BOOL sel = ((NSInteger)i == themeIdx);
            DSGlassButton *tb = self->_themeButtons[i];
            tb.backgroundColor = sel
                ? [accent colorWithAlphaComponent:0.28]
                : [UIColor colorWithWhite:1.0 alpha:0.10];
            tb.layer.borderWidth = sel ? 1.2 : 0.85;
            tb.layer.borderColor = sel
                ? [UIColor colorWithWhite:1.0 alpha:0.82].CGColor
                : [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
        }
        [self dsUpdatePresetButtons];
    };

    if (animated) {
        [UIView animateWithDuration:0.28 animations:apply];
    } else {
        apply();
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self dsApplyOrientation];
}

- (BOOL)prefersStatusBarHidden { return YES; }

- (void)dsUpdateQuickStreamerButton {
    BOOL on = _streamerSwitch.on;
    if (on) {
        _quickStreamerButton.backgroundColor = [UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:0.32];
        _quickStreamerButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.32 alpha:0.80].CGColor;
        _quickStreamerButton.tintColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.42 alpha:1.0];
    } else {
        _quickStreamerButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.13];
        _quickStreamerButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.34].CGColor;
        _quickStreamerButton.tintColor = [UIColor colorWithWhite:1.0 alpha:0.86];
    }
}

- (void)dsUpdatePresetButtons {
    for (NSUInteger i = 0; i < _presetButtons.count; i++) {
        BOOL sel = ((NSInteger)i == _selectedPresetIdx);
        DSGlassButton *b = _presetButtons[i];
        b.backgroundColor = sel
            ? [(_currentAccentColor ?: [UIColor colorWithRed:0.22 green:0.76 blue:1.0 alpha:1.0]) colorWithAlphaComponent:0.46]
            : UIColor.clearColor;
        b.layer.borderWidth = sel ? 0.85 : 0.0;
        b.layer.borderColor = sel ? [UIColor colorWithWhite:1.0 alpha:0.65].CGColor : UIColor.clearColor.CGColor;
        [b setTitleColor:[UIColor colorWithWhite:1.0 alpha:(sel ? 1.0 : 0.72)] forState:UIControlStateNormal];
    }
}

- (void)dsUpdateDockAnimated:(BOOL)animated {
    if (_dockButtons.count == 0) return;
    NSInteger idx = MIN(MAX(_activeTab, 0), (NSInteger)_dockButtons.count - 1);
    for (NSUInteger i = 0; i < _dockButtons.count; i++) {
        BOOL active = (i == (NSUInteger)idx);
        _dockButtons[i].alpha = active ? 1.0 : 0.64;
    }
    CGRect target = CGRectInset(_dockButtons[idx].frame, 3.0, 3.0);
    void (^apply)(void) = ^{
        self->_dockLens.frame = target;
        self->_dockLensGradient.frame = self->_dockLens.bounds;
    };
    if (animated) {
        [UIView animateWithDuration:0.34
                              delay:0.0
             usingSpringWithDamping:0.76
              initialSpringVelocity:0.38
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:apply
                         completion:nil];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        apply();
        [CATransaction commit];
    }
}

- (void)dsSelectTab:(NSInteger)tab animated:(BOOL)animated {
    tab = MIN(MAX(tab, 0), 2);
    NSInteger oldTab = _activeTab;
    if (oldTab == tab) {
        [self dsUpdateDockAnimated:animated];
        return;
    }
    UIView *oldPage = _pages[oldTab];
    UIView *newPage = _pages[tab];
    CGFloat dir = (tab > oldTab) ? 1.0 : -1.0;

    _activeTab = tab;
    [self dsUpdateDockAnimated:animated];

    CGRect vpBounds = _pageViewport.bounds;
    newPage.frame = vpBounds;
    [self dsLayoutPageAtIndex:tab];

    if (!animated || CGRectIsEmpty(vpBounds)) {
        for (NSInteger i = 0; i < (NSInteger)_pages.count; i++) {
            _pages[i].hidden = (i != tab);
            _pages[i].alpha = (i == tab) ? 1.0 : 0.0;
            _pages[i].transform = CGAffineTransformIdentity;
        }
        return;
    }

    newPage.hidden = NO;
    newPage.alpha = 0.0;
    newPage.transform = CGAffineTransformMakeTranslation(dir * 16.0, 0.0);

    [UIView animateWithDuration:0.26
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.26
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        oldPage.alpha = 0.0;
        oldPage.transform = CGAffineTransformMakeTranslation(-dir * 16.0, 0.0);
        newPage.alpha = 1.0;
        newPage.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        (void)finished;
        if (self->_activeTab != oldTab) {
            oldPage.hidden = YES;
            oldPage.transform = CGAffineTransformIdentity;
        }
    }];
}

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
    ds_apply_streamer_mode(_streamerSwitch.on);

    _speedValueLabel.text = [NSString stringWithFormat:@"%.0f%%", _speedSlider.value * 100.0f];
    _fovValueLabel.text = [NSString stringWithFormat:@"%.0f", _fovSlider.value];
    _headValueLabel.text = [NSString stringWithFormat:@"%d%%", headRateInt];
    [self dsUpdateQuickStreamerButton];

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
    [defaults setBool:_streamerSwitch.on forKey:kDSFFStreamerModeKey];
    [defaults setFloat:_fovSlider.value forKey:kDSFFSilentFovKey];
    [defaults setFloat:_speedSlider.value forKey:kDSFFAimSpeedKey];
    [defaults setFloat:(float)headRateInt forKey:kDSFFHeadRateKey];
}

- (void)dsSetExpanded:(BOOL)expanded {
    g_hostedMenuExpanded = expanded;
    BOOL changed = (_panelVisible != expanded);
    _panelVisible = expanded;

    if (!changed) {
        _toggleButton.hidden = expanded;
        _toggleButton.alpha = expanded ? 0.0 : 1.0;
        if (expanded && _panelView.hidden) {
            _panelView.hidden = NO;
            _panelView.alpha = 1.0;
            _panelView.transform = CGAffineTransformIdentity;
            [self dsLayoutMenu];
        }
        return;
    }

    if (expanded) {
        _panelView.hidden = NO;
        _panelView.transform = CGAffineTransformIdentity;
        [self dsLayoutMenu];
        [self dsRefreshStatus];
        _panelView.alpha = 0.0;
        _panelView.transform = CGAffineTransformMakeScale(0.92, 0.92);
        [UIView animateWithDuration:0.32
                              delay:0.0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self->_panelView.alpha = 1.0;
            self->_panelView.transform = CGAffineTransformIdentity;
            self->_toggleButton.alpha = 0.0;
            self->_toggleButton.transform = CGAffineTransformMakeScale(0.62, 0.62);
        } completion:^(BOOL finished) {
            (void)finished;
            if (self->_panelVisible) {
                self->_toggleButton.hidden = YES;
                self->_toggleButton.transform = CGAffineTransformIdentity;
            }
        }];
    } else {
        _toggleButton.hidden = NO;
        _toggleButton.alpha = 0.0;
        _toggleButton.transform = CGAffineTransformMakeScale(0.62, 0.62);
        [UIView animateWithDuration:0.20
                              delay:0.0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.3
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self->_panelView.alpha = 0.0;
            self->_panelView.transform = CGAffineTransformMakeScale(0.93, 0.93);
            self->_toggleButton.alpha = 1.0;
            self->_toggleButton.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            (void)finished;
            if (!self->_panelVisible) {
                self->_panelView.hidden = YES;
                self->_panelView.transform = CGAffineTransformIdentity;
            }
        }];
    }
}

- (void)dsLayoutSwitchRows:(NSArray<UILabel *> *)labels
                  switches:(NSArray<DSGlassSwitch *> *)switches
                  dividers:(NSArray<UIView *> *)dividers
                    inCard:(DSCrystalCardView *)card {
    CGFloat w = CGRectGetWidth(card.bounds);
    CGFloat h = CGRectGetHeight(card.bounds);
    CGFloat topY = 30.0;
    CGFloat availH = MAX(20.0, h - topY - 6.0);
    NSUInteger count = labels.count;
    if (count == 0) return;
    CGFloat rowH = availH / (CGFloat)count;
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat y = topY + (CGFloat)i * rowH;
        labels[i].frame = CGRectMake(12.0, y, MAX(20.0, w - 70.0), rowH);
        switches[i].frame = CGRectMake(w - 56.0, y + (rowH - 24.0) * 0.5, 44.0, 24.0);
        if (i < dividers.count) {
            dividers[i].frame = CGRectMake(12.0, y + rowH - 0.5, MAX(0.0, w - 24.0), 0.5);
        }
    }
}

- (void)dsLayoutPageAtIndex:(NSInteger)idx {
    CGRect vb = _pageViewport.bounds;
    CGFloat vw = CGRectGetWidth(vb);
    CGFloat vh = CGRectGetHeight(vb);
    if (vw <= 1.0 || vh <= 1.0) return;
    CGFloat gap = 10.0;

    if (idx == 0) {
        CGFloat halfW = floor((vw - gap) * 0.5);
        _espLeftCard.frame = CGRectMake(0.0, 0.0, halfW, vh);
        _espRightCard.frame = CGRectMake(halfW + gap, 0.0, vw - halfW - gap, vh);
        [self dsLayoutSwitchRows:_espLeftLabels switches:_espLeftSwitches dividers:_espLeftDividers inCard:_espLeftCard];
        [self dsLayoutSwitchRows:_espRightLabels switches:_espRightSwitches dividers:_espRightDividers inCard:_espRightCard];
    } else if (idx == 1) {
        CGFloat leftW = floor((vw - gap) * 0.46);
        CGFloat rightW = vw - gap - leftW;
        _aimLeftCard.frame = CGRectMake(0.0, 0.0, leftW, vh);
        _aimRightCard.frame = CGRectMake(leftW + gap, 0.0, rightW, vh);

        CGFloat rH = 36.0;
        _aimbotLabel.frame = CGRectMake(12.0, 30.0, MAX(20.0, leftW - 70.0), rH);
        _aimbotSwitch.frame = CGRectMake(leftW - 56.0, 30.0 + (rH - 24.0) * 0.5, 44.0, 24.0);
        _aimRowDivider.frame = CGRectMake(12.0, 66.0, MAX(0.0, leftW - 24.0), 0.5);
        _showFovLabel.frame = CGRectMake(12.0, 67.0, MAX(20.0, leftW - 70.0), rH);
        _showFovSwitch.frame = CGRectMake(leftW - 56.0, 67.0 + (rH - 24.0) * 0.5, 44.0, 24.0);

        CGFloat trackH = 30.0;
        CGFloat trackY = MAX(124.0, vh - trackH - 12.0);
        _presetCaptionLabel.frame = CGRectMake(12.0, trackY - 17.0, leftW - 24.0, 14.0);
        _presetTrack.frame = CGRectMake(12.0, trackY, MAX(40.0, leftW - 24.0), trackH);
        CGFloat segW = CGRectGetWidth(_presetTrack.bounds) / 3.0;
        for (NSUInteger i = 0; i < _presetButtons.count; i++) {
            _presetButtons[i].frame = CGRectInset(CGRectMake((CGFloat)i * segW, 0.0, segW, trackH), 2.0, 2.0);
        }

        CGFloat sTop = 32.0;
        CGFloat sBlock = MAX(42.0, (vh - sTop - 8.0) / 3.0);
        NSArray<UILabel *> *tLabels = @[_speedTitleLabel, _fovTitleLabel, _headTitleLabel];
        NSArray<UILabel *> *vLabels = @[_speedValueLabel, _fovValueLabel, _headValueLabel];
        NSArray<DSGlassSlider *> *sliders = @[_speedSlider, _fovSlider, _headRateSlider];
        for (NSUInteger i = 0; i < 3; i++) {
            CGFloat y = sTop + (CGFloat)i * sBlock;
            tLabels[i].frame = CGRectMake(12.0, y, rightW * 0.60, 16.0);
            vLabels[i].frame = CGRectMake(rightW * 0.60, y, rightW * 0.40 - 12.0, 16.0);
            sliders[i].frame = CGRectMake(12.0, y + 18.0, MAX(20.0, rightW - 24.0), 22.0);
        }
    } else if (idx == 2) {
        CGFloat leftW = floor((vw - gap) * 0.48);
        CGFloat rightW = vw - gap - leftW;
        _sysLeftCard.frame = CGRectMake(0.0, 0.0, leftW, vh);
        _sysRightCard.frame = CGRectMake(leftW + gap, 0.0, rightW, vh);

        _streamerLabel.frame = CGRectMake(12.0, 32.0, MAX(20.0, leftW - 70.0), 34.0);
        _streamerSwitch.frame = CGRectMake(leftW - 56.0, 37.0, 44.0, 24.0);
        _sysDivider.frame = CGRectMake(12.0, 72.0, MAX(0.0, leftW - 24.0), 0.5);
        _streamerHintLabel.frame = CGRectMake(12.0, 78.0, MAX(20.0, leftW - 24.0), MAX(28.0, vh - 126.0));
        _resetButton.frame = CGRectMake(12.0, vh - 42.0, MAX(20.0, leftW - 24.0), 32.0);

        CGFloat pad = 10.0;
        CGFloat tGap = 7.0;
        CGFloat tTop = 32.0;
        CGFloat gridW = MAX(40.0, rightW - pad * 2.0);
        CGFloat gridH = MAX(40.0, vh - tTop - pad);
        CGFloat cellW = floor((gridW - tGap) * 0.5);
        CGFloat cellH = floor((gridH - tGap * 2.0) / 3.0);
        for (NSUInteger i = 0; i < _themeButtons.count; i++) {
            NSInteger r = (NSInteger)i / 2;
            NSInteger c = (NSInteger)i % 2;
            CGFloat x = pad + c * (cellW + tGap);
            CGFloat w = (c == 1) ? (rightW - pad - x) : cellW;
            CGFloat y = tTop + r * (cellH + tGap);
            _themeButtons[i].frame = CGRectMake(x, y, w, cellH);
            _themeDots[i].frame = CGRectMake(8.0, (cellH - 12.0) * 0.5, 12.0, 12.0);
        }
    }
}

- (void)dsLayoutMenu {
    CGRect bounds = _contentView.bounds;
    CGFloat boundsW = CGRectGetWidth(bounds);
    CGFloat boundsH = CGRectGetHeight(bounds);
    if (boundsW <= 0.0 || boundsH <= 0.0) return;

    CGFloat panelW = (boundsW >= boundsH)
        ? MIN((CGFloat)468.0, MAX((CGFloat)330.0, boundsW - 28.0))
        : MIN((CGFloat)356.0, MAX((CGFloat)290.0, boundsW - 20.0));
    CGFloat panelH = (boundsW >= boundsH)
        ? MIN((CGFloat)286.0, MAX((CGFloat)238.0, boundsH - 20.0))
        : MIN((CGFloat)314.0, MAX((CGFloat)258.0, boundsH - 40.0));

    CGPoint buttonAnchor = _hasButtonAnchor
        ? CGPointMake(_buttonAnchorUnit.x * boundsW, _buttonAnchorUnit.y * boundsH)
        : CGPointMake(20.0 + kDSHostedMenuButtonSize * 0.5,
                      58.0 + kDSHostedMenuButtonSize * 0.5);
    CGFloat buttonHalf = kDSHostedMenuButtonSize * 0.5;
    buttonAnchor.x = MIN(MAX(buttonAnchor.x, buttonHalf + 6.0), boundsW - buttonHalf - 6.0);
    buttonAnchor.y = MIN(MAX(buttonAnchor.y, buttonHalf + 6.0), boundsH - buttonHalf - 6.0);
    _buttonAnchorUnit = CGPointMake(buttonAnchor.x / MAX(boundsW, 1.0),
                                    buttonAnchor.y / MAX(boundsH, 1.0));
    _toggleButton.bounds = CGRectMake(0, 0, kDSHostedMenuButtonSize, kDSHostedMenuButtonSize);
    _toggleButton.center = buttonAnchor;
    _toggleBlurView.frame = _toggleButton.bounds;

    if (!_panelVisible) {
        return;
    }

    CGPoint panelAnchor = _hasPanelAnchor
        ? CGPointMake(_panelAnchorUnit.x * boundsW, _panelAnchorUnit.y * boundsH)
        : CGPointMake(boundsW * 0.5, boundsH * 0.5);
    panelAnchor.x = MIN(MAX(panelAnchor.x, panelW * 0.5 + 8.0), boundsW - panelW * 0.5 - 8.0);
    panelAnchor.y = MIN(MAX(panelAnchor.y, panelH * 0.5 + 8.0), boundsH - panelH * 0.5 - 8.0);
    _panelAnchorUnit = CGPointMake(panelAnchor.x / MAX(boundsW, 1.0),
                                   panelAnchor.y / MAX(boundsH, 1.0));

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _panelView.bounds = CGRectMake(0.0, 0.0, panelW, panelH);
    _panelView.center = panelAnchor;
    _panelGlassView.frame = _panelView.bounds;
    _blurView.frame = _panelGlassView.bounds;
    _auroraTintLayer.frame = _panelGlassView.bounds;
    _specularTopLayer.frame = _panelGlassView.bounds;

    // Header
    CGFloat headerH = 44.0;
    _headerView.frame = CGRectMake(0.0, 0.0, panelW, headerH);
    _brandPill.frame = CGRectMake(14.0, 9.0, 84.0, 26.0);
    _liveDot.frame = CGRectMake(10.0, 9.5, 7.0, 7.0);
    _brandLabel.frame = CGRectMake(22.0, 3.0, 56.0, 20.0);

    _closeButton.frame = CGRectMake(panelW - 42.0, 8.0, 28.0, 28.0);
    _quickStreamerButton.frame = CGRectMake(panelW - 76.0, 8.0, 28.0, 28.0);
    _headerStatusLabel.frame = CGRectMake(106.0, 12.0, MAX(40.0, panelW - 190.0), 20.0);

    // Top Liquid Glass Capsule Tab Bar (above cards)
    CGFloat dockH = 32.0;
    CGFloat dockW = panelW - 28.0;
    CGFloat dockY = headerH + 2.0;
    _bottomDock.frame = CGRectMake(14.0, dockY, dockW, dockH);
    CGFloat segW = dockW / 3.0;
    for (NSUInteger i = 0; i < _dockButtons.count; i++) {
        _dockButtons[i].frame = CGRectMake((CGFloat)i * segW, 0.0, segW, dockH);
    }

    // Content Viewport (below top tab bar)
    CGFloat vpTop = dockY + dockH + 10.0;
    CGFloat vpH = MAX(100.0, panelH - vpTop - 12.0);
    _pageViewport.frame = CGRectMake(14.0, vpTop, panelW - 28.0, vpH);
    for (NSInteger i = 0; i < (NSInteger)_pages.count; i++) {
        _pages[i].frame = _pageViewport.bounds;
        [self dsLayoutPageAtIndex:i];
    }

    [self dsUpdateDockAnimated:NO];
    [CATransaction commit];
}

- (void)dsRefreshStatus {
    if (!_panelVisible) return;
    char buf[128] = {};
    ds_ff_copy_status(buf, sizeof(buf));
    if (buf[0] != '\0') {
        NSString *txt = [NSString stringWithUTF8String:buf] ?: @"";
        _headerStatusLabel.text = txt;
        BOOL attached = [txt containsString:@"PID:"];
        _liveDot.backgroundColor = attached
            ? [UIColor colorWithRed:0.25 green:0.94 blue:0.65 alpha:1.0]
            : [UIColor colorWithRed:1.00 green:0.76 blue:0.24 alpha:1.0];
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

- (void)dsDockTabTapped:(UIButton *)sender {
    [self dsSelectTab:sender.tag animated:YES];
}

- (void)dsQuickStreamerTapped:(UIButton *)sender {
    (void)sender;
    [_streamerSwitch setOn:!_streamerSwitch.on animated:YES];
    [self dsSyncSettingsToReader];
}

- (void)dsSettingChanged:(id)sender {
    (void)sender;
    [self dsSyncSettingsToReader];
}

- (void)dsSliderChanged:(UISlider *)sender {
    (void)sender;
    _selectedPresetIdx = -1;
    [self dsUpdatePresetButtons];
    [self dsSyncSettingsToReader];
}

- (void)dsPresetTapped:(UIButton *)sender {
    NSInteger idx = MIN(MAX(sender.tag, 0), 2);
    _selectedPresetIdx = idx;
    const float fovs[3]   = { 75.0f, 110.0f, 160.0f };
    const float speeds[3] = { 0.28f, 0.45f,  0.75f  };
    const float heads[3]  = { 30.0f, 50.0f,  80.0f  };
    [_fovSlider setValue:fovs[idx] animated:YES];
    [_speedSlider setValue:speeds[idx] animated:YES];
    [_headRateSlider setValue:heads[idx] animated:YES];
    [self dsUpdatePresetButtons];
    [self dsSyncSettingsToReader];
}

- (void)dsThemeButtonTapped:(UIButton *)sender {
    [self dsApplyThemeIndex:sender.tag animated:YES];
}

- (void)dsResetTapped:(UIButton *)sender {
    (void)sender;
    [_espSwitch setOn:YES animated:YES];
    [_boxSwitch setOn:YES animated:YES];
    [_lineSwitch setOn:YES animated:YES];
    [_healthSwitch setOn:YES animated:YES];
    [_nameDistSwitch setOn:YES animated:YES];
    [_botsSwitch setOn:YES animated:YES];
    [_skeletonSwitch setOn:YES animated:YES];
    [_weaponSwitch setOn:YES animated:YES];
    [_aimbotSwitch setOn:NO animated:YES];
    [_showFovSwitch setOn:YES animated:YES];
    [_streamerSwitch setOn:NO animated:YES];
    [_fovSlider setValue:85.0f animated:YES];
    [_speedSlider setValue:0.35f animated:YES];
    [_headRateSlider setValue:40.0f animated:YES];
    _selectedPresetIdx = -1;
    [self dsApplyThemeIndex:0 animated:YES];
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
    anchor.x = MIN(MAX(anchor.x, half + 6.0), boundsW - half - 6.0);
    anchor.y = MIN(MAX(anchor.y, half + 6.0), boundsH - half - 6.0);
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
    anchor.x = MIN(MAX(anchor.x, panelW * 0.5 + 8.0), boundsW - panelW * 0.5 - 8.0);
    anchor.y = MIN(MAX(anchor.y, panelH * 0.5 + 8.0), boundsH - panelH * 0.5 - 8.0);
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
        if (view == _toggleButton) return !_toggleButton.hidden;
        if (view == _panelView) return _panelVisible;
    }
    return NO;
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
    ds_apply_streamer_mode(g_dsStreamerMode);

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
