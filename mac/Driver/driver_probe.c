// Loads any AudioServerPlugIn bundle outside coreaudiod and prints which standard properties each
// of its objects answers, for comparing a working driver with ours. Reads the factory name from
// the bundle's Info.plist. Usage: driver_probe <path to .driver>
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>

static OSStatus Changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    (void)h; (void)o; (void)n; (void)a;
    return 0;
}
static OSStatus Copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *d) {
    (void)h; (void)k;
    *d = NULL;
    return 0;
}
static OSStatus Write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef d) {
    (void)h; (void)k; (void)d;
    return 0;
}
static OSStatus Delete(AudioServerPlugInHostRef h, CFStringRef k) {
    (void)h; (void)k;
    return 0;
}
static OSStatus Config(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 a, void *b) {
    (void)h; (void)o; (void)a; (void)b;
    return 0;
}
static AudioServerPlugInHostInterface gHost = {Changed, Copy, Write, Delete, (void *)Config};
static AudioServerPlugInDriverRef drv;

#ifdef ALL_SELECTORS
#include "/tmp/all_selectors.h"
#else
static const AudioObjectPropertySelector kSel[] = {
    'bcls', 'clas', 'stdv', 'lnam', 'lmak', 'ownd', 'ctrl', 'uid ', 'muid', 'tran', 'akin', 'clkd', 'livn', 'goin',
    'dflt', 'sflt', 'ltnc', 'saft', 'stm#', 'nsrt', 'nsr#', 'hidn', 'ring', 'dch2', 'srnd', 'icon', 'cist', 'clok',
    'box#', 'uidb', 'dev#', 'uidd', 'rsrc', 'bxnm', 'sact', 'sdir', 'term', 'schn', 'sfmt', 'pft ', 'sfma', 'pfta',
    'cust', 'lchn', 'lcnn', 'fsiz', 'fsz#', 'vctl',
};
#endif
static const AudioObjectPropertyScope kScope[] = {'glob', 'inpt', 'outp'};

static void Name(UInt32 v, char out[5]) {
    out[0] = (char)(v >> 24); out[1] = (char)(v >> 16); out[2] = (char)(v >> 8); out[3] = (char)v; out[4] = 0;
}

static void Probe(AudioObjectID obj, int depth) {
    AudioObjectPropertyAddress a = {'clas', 'glob', 0};
    AudioClassID cls = 0;
    UInt32 size = sizeof(cls);
    (*drv)->GetPropertyData(drv, obj, 0, &a, 0, NULL, size, &size, &cls);
    char c[5];
    Name(cls, c);
    printf("%*sobject %u class '%s'\n", depth * 2, "", obj, c);
    for (unsigned i = 0; i < sizeof(kSel) / sizeof(kSel[0]); i++) {
        char line[64] = "";
        int any = 0;
        for (unsigned s = 0; s < 3; s++) {
            AudioObjectPropertyAddress p = {kSel[i], kScope[s], 0};
            Boolean has = (*drv)->HasProperty(drv, obj, 0, &p);
            if (has) {
                UInt32 sz = 0;
                OSStatus st = (*drv)->GetPropertyDataSize(drv, obj, 0, &p, 0, NULL, &sz);
                char sc[5];
                Name(kScope[s], sc);
                char part[24];
                snprintf(part, sizeof(part), " %s:%u%s", sc, sz, st ? "!" : "");
                strncat(line, part, sizeof(line) - strlen(line) - 1);
                any = 1;
            }
        }
        if (any) {
            char n[5];
            Name(kSel[i], n);
            printf("%*s  '%s'%s\n", depth * 2, "", n, line);
        }
    }
    // Owned objects, unfiltered, then with each class as qualifier.
    AudioObjectPropertyAddress o = {'ownd', 'glob', 0};
    AudioObjectID ids[32];
    size = sizeof(ids);
    if ((*drv)->GetPropertyData(drv, obj, 0, &o, 0, NULL, size, &size, ids) != 0) return;
    UInt32 n = size / sizeof(AudioObjectID);
    const AudioClassID quals[] = {'abox', 'adev', 'astr', 'actl', 'aplg'};
    for (unsigned q = 0; q < 5; q++) {
        AudioObjectID qi[32];
        UInt32 qs = sizeof(qi);
        (*drv)->GetPropertyData(drv, obj, 0, &o, sizeof(AudioClassID), &quals[q], qs, &qs, qi);
        char qn[5];
        Name(quals[q], qn);
        printf("%*s  owned with qualifier '%s': %u\n", depth * 2, "", qn, (unsigned)(qs / sizeof(AudioObjectID)));
    }
    for (UInt32 i = 0; i < n && depth < 3; i++) Probe(ids[i], depth + 1);
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], (CFIndex)strlen(argv[1]), true);
    CFBundleRef b = CFBundleCreate(NULL, url);
    CFDictionaryRef f = CFBundleGetValueForInfoDictionaryKey(b, CFSTR("CFPlugInFactories"));
    if (f == NULL || CFDictionaryGetCount(f) < 1) {
        printf("no factories\n");
        return 1;
    }
    const void *vals[4];
    CFDictionaryGetKeysAndValues(f, NULL, vals);
    char fn[256];
    CFStringGetCString(vals[0], fn, sizeof(fn), kCFStringEncodingUTF8);
    CFURLRef exe = CFBundleCopyExecutableURL(b);
    char path[1024];
    CFURLGetFileSystemRepresentation(exe, true, (UInt8 *)path, sizeof(path));
    void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    void *(*create)(CFAllocatorRef, CFUUIDRef) = lib ? dlsym(lib, fn) : NULL;
    if (!create) {
        printf("cannot load %s (%s)\n", path, dlerror());
        return 1;
    }
    void *unk = create(NULL, kAudioServerPlugInTypeUUID);
    (*(AudioServerPlugInDriverRef)unk)->QueryInterface(unk, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),
                                                        (LPVOID *)&drv);
    AudioServerPlugInHostInterface *hp = &gHost;
    printf("Initialize -> %d\n", (int)(*drv)->Initialize(drv, hp));
    Probe(kAudioObjectPlugInObject, 0);
    return 0;
}
