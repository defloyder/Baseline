#include "Sensors.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <string.h>
#include <time.h>

// ───────────────────────── SMC ─────────────────────────

typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } SMCLimits;
typedef struct { uint32_t size, type; uint8_t attributes; } SMCInfo;
typedef struct {
    uint32_t key; SMCVersion version; SMCLimits limits; SMCInfo info;
    uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32];
} SMCData;

#define FOURCC(s) ((uint32_t)(s)[0] << 24 | (uint32_t)(s)[1] << 16 | (uint32_t)(s)[2] << 8 | (uint32_t)(s)[3])
#define TYPE_FLT FOURCC("flt ")
#define MAX_KEYS 64

static io_connect_t smc;
static uint32_t cpuKeys[MAX_KEYS], gpuKeys[MAX_KEYS];
static int cpuCount, gpuCount, fanCount;

static bool smc_call(SMCData *in, SMCData *out) {
    size_t size = sizeof *out;
    return IOConnectCallStructMethod(smc, 2, in, sizeof *in, out, &size) == KERN_SUCCESS && out->result == 0;
}

static bool smc_info(uint32_t key, SMCInfo *info) {
    SMCData in = {.key = key, .data8 = 9}, out = {0};
    if (!smc_call(&in, &out)) return false;
    *info = out.info;
    return true;
}

static bool smc_bytes(uint32_t key, uint32_t size, uint8_t bytes[32]) {
    SMCData in = {.key = key, .data8 = 5}, out = {0};
    in.info.size = size;
    if (!smc_call(&in, &out)) return false;
    memcpy(bytes, out.bytes, 32);
    return true;
}

static float smc_float(uint32_t key) {
    uint8_t b[32]; float v;
    if (!smc_bytes(key, 4, b)) return 0;
    memcpy(&v, b, 4);
    return v == v ? v : 0;
}

static uint32_t smc_key_at(uint32_t index) {
    SMCData in = {.data8 = 8, .data32 = index}, out = {0};
    return smc_call(&in, &out) ? out.key : 0;
}

static void smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &smc);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) { smc = 0; return; }

    uint8_t b[32];
    if (!smc_bytes(FOURCC("#KEY"), 4, b)) return;
    uint32_t total = FOURCC(b);

    // Ключи отсортированы: двоичным поиском находим начало "T", затем идём подряд.
    uint32_t lo = 0, hi = total;
    while (lo < hi) {
        uint32_t mid = (lo + hi) / 2;
        if (smc_key_at(mid) < FOURCC("T\0\0\0")) lo = mid + 1; else hi = mid;
    }
    for (uint32_t i = lo; i < total; i++) {
        uint32_t key = smc_key_at(i);
        if (key >> 24 != 'T') break;
        char c = (char)(key >> 16);
        bool cpu = c == 'p' || c == 'e', gpu = c == 'g';
        SMCInfo info;
        if ((!cpu && !gpu) || !smc_info(key, &info) || info.type != TYPE_FLT) continue;
        if (cpu && cpuCount < MAX_KEYS) cpuKeys[cpuCount++] = key;
        if (gpu && gpuCount < MAX_KEYS) gpuKeys[gpuCount++] = key;
    }
    if (smc_bytes(FOURCC("FNum"), 1, b)) fanCount = b[0] > BL_MAX_FANS ? BL_MAX_FANS : b[0];
}

// Обесточенные блоки отдают мусор, поэтому учитываем только правдоподобные значения.
static void smc_group(const uint32_t *keys, int n, float *avg, float *max) {
    float sum = 0, top = 0; int used = 0;
    for (int i = 0; i < n; i++) {
        float v = smc_float(keys[i]);
        if (v < 10 || v > 125) continue;
        sum += v; used++;
        if (v > top) top = v;
    }
    *avg = used ? sum / used : 0;
    *max = top;
}

// ───────────────────────── HID ─────────────────────────

typedef const void *HIDRef;
extern HIDRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(HIDRef, CFDictionaryRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(HIDRef);
extern CFTypeRef IOHIDServiceClientCopyProperty(HIDRef, CFStringRef);
extern CFTypeRef IOHIDServiceClientCopyEvent(HIDRef, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(CFTypeRef, int32_t);

#define MAX_HID 48
static HIDRef hidClient, ssdSensors[MAX_HID], batterySensors[MAX_HID], dieSensors[MAX_HID];
static int ssdCount, batteryCount, dieCount;

static void hid_open(void) {
    hidClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!hidClient) return;
    int page = 0xff00, usage = 5;
    CFNumberRef values[2] = {CFNumberCreate(NULL, kCFNumberIntType, &page), CFNumberCreate(NULL, kCFNumberIntType, &usage)};
    CFStringRef keys[2] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
    CFDictionaryRef match = CFDictionaryCreate(NULL, (const void **)keys, (const void **)values, 2,
                                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDEventSystemClientSetMatching(hidClient, match);
    CFRelease(match); CFRelease(values[0]); CFRelease(values[1]);

    CFArrayRef services = IOHIDEventSystemClientCopyServices(hidClient);
    if (!services) return;
    for (CFIndex i = 0; i < CFArrayGetCount(services); i++) {
        HIDRef s = CFArrayGetValueAtIndex(services, i);
        CFStringRef name = IOHIDServiceClientCopyProperty(s, CFSTR("Product"));
        if (!name) continue;
        if (CFStringHasPrefix(name, CFSTR("NAND")) && ssdCount < MAX_HID) ssdSensors[ssdCount++] = CFRetain(s);
        else if (CFStringHasPrefix(name, CFSTR("gas gauge")) && batteryCount < MAX_HID) batterySensors[batteryCount++] = CFRetain(s);
        else if (CFStringFind(name, CFSTR("tdie"), 0).location != kCFNotFound && dieCount < MAX_HID) dieSensors[dieCount++] = CFRetain(s);
        CFRelease(name);
    }
    CFRelease(services);
}

static void hid_group(HIDRef *sensors, int n, float *avg, float *max) {
    float sum = 0, top = 0; int used = 0;
    for (int i = 0; i < n; i++) {
        CFTypeRef event = IOHIDServiceClientCopyEvent(sensors[i], 15, 0, 0);
        if (!event) continue;
        float v = (float)IOHIDEventGetFloatValue(event, 15 << 16);
        CFRelease(event);
        if (v < 5 || v > 125) continue;
        sum += v; used++;
        if (v > top) top = v;
    }
    *avg = used ? sum / used : 0;
    if (max) *max = top;
}

// ─────────────────────── IOReport ───────────────────────

extern CFMutableDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern void IOReportMergeChannels(CFMutableDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFTypeRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetGroup(CFDictionaryRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int32_t IOReportStateGetCount(CFDictionaryRef);
extern CFStringRef IOReportStateGetNameForIndex(CFDictionaryRef, int32_t);
extern int64_t IOReportStateGetResidency(CFDictionaryRef, int32_t);

#define MAX_STATES 40
typedef struct { float mhz[MAX_STATES]; int count; } FreqTable;
typedef struct { double weighted, active; bool known; } FreqSum;

static CFTypeRef subscription;
static CFMutableDictionaryRef subscribed;
static CFDictionaryRef lastSample;
static uint64_t lastTime;
static FreqTable effTable, perfTable, gpuTable;

static bool wanted_energy(CFStringRef n) {
    return CFStringHasSuffix(n, CFSTR("CPU Energy")) || CFStringHasSuffix(n, CFSTR("GPU Energy")) ||
           CFStringHasPrefix(n, CFSTR("ANE")) || CFStringHasPrefix(n, CFSTR("DRAM"));
}

// Подписываемся только на нужные каналы: так каждый замер в разы дешевле.
static CFMutableDictionaryRef channels(CFStringRef group, CFStringRef sub, bool energy) {
    CFMutableDictionaryRef all = IOReportCopyChannelsInGroup(group, sub, 0, 0, 0);
    if (!all) return NULL;
    CFMutableDictionaryRef copy = CFDictionaryCreateMutableCopy(NULL, 0, all);
    CFArrayRef list = CFDictionaryGetValue(all, CFSTR("IOReportChannels"));
    CFMutableArrayRef keep = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        CFDictionaryRef ch = CFArrayGetValueAtIndex(list, i);
        CFStringRef name = IOReportChannelGetChannelName(ch);
        if (!name) continue;
        if (energy ? wanted_energy(name)
                   : CFStringFind(name, CFSTR("CPU"), 0).location != kCFNotFound || CFEqual(name, CFSTR("GPUPH")))
            CFArrayAppendValue(keep, ch);
    }
    CFDictionarySetValue(copy, CFSTR("IOReportChannels"), keep);
    CFRelease(keep); CFRelease(all);
    return copy;
}

static void load_table(io_service_t pmgr, CFStringRef key, FreqTable *t) {
    CFDataRef data = IORegistryEntryCreateCFProperty(pmgr, key, NULL, 0);
    if (!data) return;
    if (CFGetTypeID(data) == CFDataGetTypeID()) {
        const uint8_t *p = CFDataGetBytePtr(data);
        for (CFIndex i = 0; i + 8 <= CFDataGetLength(data) && t->count < MAX_STATES; i += 8) {
            uint32_t raw; memcpy(&raw, p + i, 4);
            if (!raw) continue;
            t->mhz[t->count++] = raw > 100000000 ? raw / 1e6f : raw / 1e3f;  // Гц или кГц, зависит от чипа
        }
    }
    CFRelease(data);
}

static void ior_open(void) {
    CFMutableDictionaryRef all = channels(CFSTR("Energy Model"), NULL, true);
    CFMutableDictionaryRef cpu = channels(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), false);
    CFMutableDictionaryRef gpu = channels(CFSTR("GPU Stats"), CFSTR("GPU Performance States"), false);
    if (all) {
        if (cpu) IOReportMergeChannels(all, cpu, NULL);
        if (gpu) IOReportMergeChannels(all, gpu, NULL);
        subscription = IOReportCreateSubscription(NULL, all, &subscribed, 0, NULL);
        CFRelease(all);
    }
    if (cpu) CFRelease(cpu);
    if (gpu) CFRelease(gpu);

    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &it) != KERN_SUCCESS) return;
    for (io_service_t s; (s = IOIteratorNext(it)); IOObjectRelease(s)) {
        io_name_t name;
        if (IORegistryEntryGetName(s, name) != KERN_SUCCESS || strcmp(name, "pmgr")) continue;
        load_table(s, CFSTR("voltage-states1-sram"), &effTable);
        load_table(s, CFSTR("voltage-states5-sram"), &perfTable);
        load_table(s, CFSTR("voltage-states9-sram"), &gpuTable);
    }
    IOObjectRelease(it);
}

static void add_states(CFDictionaryRef ch, const FreqTable *t, FreqSum *sum) {
    int n = IOReportStateGetCount(ch), active = 0;
    int64_t res[MAX_STATES];
    for (int i = 0; i < n; i++) {
        CFStringRef s = IOReportStateGetNameForIndex(ch, i);
        if (!s || CFEqual(s, CFSTR("IDLE")) || CFEqual(s, CFSTR("OFF")) || CFEqual(s, CFSTR("DOWN"))) continue;
        if (active < MAX_STATES) res[active++] = IOReportStateGetResidency(ch, i);
    }
    // У GPU состояний бывает больше, чем частот (M5: 15 против 12), лишние верхние не используются.
    // Если они вдруг заняты, чип незнакомый: лучше ничего, чем неверная частота.
    if (t->count == 0 || active < t->count) return;
    for (int i = t->count; i < active; i++) if (res[i] > 0) return;
    sum->known = true;
    for (int i = 0; i < t->count; i++) { sum->weighted += (double)res[i] * t->mhz[i]; sum->active += res[i]; }
}

static double joules(CFDictionaryRef ch) {
    double v = (double)IOReportSimpleGetIntegerValue(ch, 0);
    CFStringRef unit = IOReportChannelGetUnitLabel(ch);
    if (!unit) return 0;
    if (CFStringHasPrefix(unit, CFSTR("mJ"))) return v / 1e3;
    if (CFStringHasPrefix(unit, CFSTR("uJ"))) return v / 1e6;
    if (CFStringHasPrefix(unit, CFSTR("nJ"))) return v / 1e9;
    return 0;
}

void bl_power_reset(void) {
    if (!subscription) return;
    if (lastSample) CFRelease(lastSample);
    lastSample = IOReportCreateSamples(subscription, subscribed, NULL);
    lastTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void bl_read_power(BLPower *out) {
    memset(out, 0, sizeof *out);
    if (!subscription) return;
    CFDictionaryRef now = IOReportCreateSamples(subscription, subscribed, NULL);
    uint64_t time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!now) return;
    CFDictionaryRef delta = lastSample ? IOReportCreateSamplesDelta(lastSample, now, NULL) : NULL;
    double seconds = (time - lastTime) / 1e9;
    if (lastSample) CFRelease(lastSample);
    lastSample = now;
    lastTime = time;
    if (!delta) return;

    double cpu = 0, gpu = 0, ane = 0, dram = 0;
    FreqSum eff = {0}, perf = {0}, gfx = {0};
    CFArrayRef list = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        CFDictionaryRef ch = CFArrayGetValueAtIndex(list, i);
        CFStringRef name = IOReportChannelGetChannelName(ch), group = IOReportChannelGetGroup(ch);
        if (!name || !group) continue;
        if (CFEqual(group, CFSTR("Energy Model"))) {
            double j = joules(ch);
            if (CFStringHasSuffix(name, CFSTR("CPU Energy"))) cpu += j;
            else if (CFStringHasSuffix(name, CFSTR("GPU Energy"))) gpu += j;
            else if (CFStringHasPrefix(name, CFSTR("ANE"))) ane += j;
            else dram += j;
        } else if (CFEqual(name, CFSTR("GPUPH"))) add_states(ch, &gpuTable, &gfx);
        else if (CFStringFind(name, CFSTR("ECPU"), 0).location != kCFNotFound) add_states(ch, &effTable, &eff);
        else if (CFStringFind(name, CFSTR("PCPU"), 0).location != kCFNotFound) add_states(ch, &perfTable, &perf);
    }
    CFRelease(delta);
    if (seconds < 0.05) return;
    out->valid = true;
    out->cpuWatts = cpu / seconds;  out->gpuWatts = gpu / seconds;
    out->aneWatts = ane / seconds;  out->dramWatts = dram / seconds;
    out->effMHz  = eff.active  > 0 ? eff.weighted  / eff.active  : eff.known  ? 0 : -1;
    out->perfMHz = perf.active > 0 ? perf.weighted / perf.active : perf.known ? 0 : -1;
    out->gpuMHz  = gfx.active  > 0 ? gfx.weighted  / gfx.active  : gfx.known  ? 0 : -1;
}

// ─────────────────────── Общее ───────────────────────

void bl_open(void) { smc_open(); hid_open(); ior_open(); }

void bl_read_smc(BLSmc *out, bool full) {
    memset(out, 0, sizeof *out);
    if (smc) smc_group(cpuKeys, cpuCount, &out->cpuTemp, &out->cpuTempMax);
    if (out->cpuTemp == 0) hid_group(dieSensors, dieCount, &out->cpuTemp, &out->cpuTempMax);
    if (!full || !smc) return;
    smc_group(gpuKeys, gpuCount, &out->gpuTemp, &out->gpuTempMax);
    out->systemWatts = smc_float(FOURCC("PSTR"));
    out->fanCount = fanCount;
    for (int i = 0; i < fanCount; i++) {
        char key[5] = {'F', (char)('0' + i), 'A', 'c', 0};
        out->fanRPM[i] = smc_float(FOURCC(key));
    }
}

void bl_read_hid(float *ssd, float *battery) {
    hid_group(ssdSensors, ssdCount, ssd, NULL);
    hid_group(batterySensors, batteryCount, battery, NULL);
}
