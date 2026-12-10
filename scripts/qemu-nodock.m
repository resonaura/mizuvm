#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <stdlib.h>

static BOOL (*orig_setActivationPolicy)(id, SEL, NSApplicationActivationPolicy) = NULL;

static BOOL mizu_setActivationPolicy(id self, SEL _cmd, NSApplicationActivationPolicy policy) {
    NSApplicationActivationPolicy forced = getenv("MIZUVM_QEMU_BACKGROUND")
        ? NSApplicationActivationPolicyProhibited
        : NSApplicationActivationPolicyAccessory;
    if (orig_setActivationPolicy) {
        return orig_setActivationPolicy(self, _cmd, forced);
    }
    return NO;
}

__attribute__((constructor))
static void mizu_qemu_nodock_init(void) {
    ProcessSerialNumber psn = { 0, kCurrentProcess };
    UInt32 mode = getenv("MIZUVM_QEMU_BACKGROUND")
        ? kProcessTransformToBackgroundApplication
        : kProcessTransformToUIElementApplication;
    TransformProcessType(&psn, mode);

    Method method = class_getInstanceMethod([NSApplication class], @selector(setActivationPolicy:));
    if (method) {
        orig_setActivationPolicy = (BOOL (*)(id, SEL, NSApplicationActivationPolicy))method_getImplementation(method);
        method_setImplementation(method, (IMP)mizu_setActivationPolicy);
    }
}
