//
//  DNDEntry.m
//  DNDMyRecording
//
//  唯一入口：初始化 SEL 表，然后在主队列上排队装 hook。
//  构造函数里不做任何重活，避免拖慢 SpringBoard 的启动。
//

#import <dlfcn.h>

#import "DNDConstants.h"
#import "DNDRecordingHook.h"
#import "DNDRuntime.h"

void *DNDOpenRecordingFramework(void) {
    static void *handle = NULL;
    if (!handle) {
        handle = dlopen(DNDRecordingFrameworkPath.fileSystemRepresentation, RTLD_LAZY | RTLD_GLOBAL);
    }
    return handle;
}

__attribute__((constructor)) static void DNDInitialize(void) {
    DNDRuntimePrepare();

    dispatch_async(dispatch_get_main_queue(), ^{
        DNDInstallRecordingHookWhenReady();
    });
}
