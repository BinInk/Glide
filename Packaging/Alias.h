// Finder's icvp property requires a Carbon alias, not a URL bookmark.
#include <CoreServices/CoreServices.h>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static inline CFDataRef _Nullable GlideImageAlias(const char * _Nonnull path) CF_RETURNS_RETAINED {
    AliasHandle handle = NULL;
    OSStatus status = FSNewAliasFromPath(NULL, path, 0, &handle, NULL);
    if (handle == NULL) return NULL;
    CFDataRef data = NULL;
    if (status == noErr) {
        HLock((Handle)handle);
        data = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)*handle, GetAliasSize(handle));
    }
    DisposeHandle((Handle)handle);
    return data;
}
#pragma clang diagnostic pop
