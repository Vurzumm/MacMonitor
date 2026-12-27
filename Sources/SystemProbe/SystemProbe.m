#include "SystemProbe.h"
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreMediaIO/CMIOHardware.h>
#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <unistd.h>

const char *mm_path(const MMTask *t) { return t->path; }
const char *mm_name(const MMTask *t) { return t->name; }
const char *mm_team(const MMSigner *s) { return s->team; }
const char *mm_identifier(const MMSigner *s) { return s->identifier; }

MMTask *mm_tasks(size_t *count) {
    *count = 0;
    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t len = 0;
    struct kinfo_proc *list = NULL;
    for (int i=0; i<3; i++) {
        if (sysctl(mib,3,NULL,&len,NULL,0)) return NULL;
        len += 64*sizeof(*list);
        list = malloc(len);
        if (!list) return NULL;
        if (!sysctl(mib,3,list,&len,NULL,0)) break;
        int e = errno;
        free(list); list = NULL;
        if (e != ENOMEM) return NULL;
    }
    if (!list) return NULL;
    size_t n = len / sizeof(*list);
    MMTask *rows = calloc(n,sizeof(*rows));
    if (!rows) { free(list); return NULL; }
    mach_timebase_info_data_t time;
    mach_timebase_info(&time);
    for (size_t i=0; i<n; i++) {
        const struct extern_proc *p = &list[i].kp_proc;
        if (p->p_stat == SZOMB) continue;
        MMTask *r = &rows[(*count)++];
        r->pid = p->p_pid;
        r->parent = list[i].kp_eproc.e_ppid;
        r->uid = list[i].kp_eproc.e_ucred.cr_uid;
        r->startUS = (uint64_t)p->p_starttime.tv_sec*1000000 + p->p_starttime.tv_usec;
        strlcpy(r->name,p->p_comm,sizeof(r->name));
        if (proc_pidpath(r->pid,r->path,sizeof(r->path)) <= 0) r->path[0] = 0;
        struct rusage_info_v2 u = {0};
        if (proc_pid_rusage(r->pid,RUSAGE_INFO_V2,(rusage_info_t *)&u) == 0) {
            r->cpuNS = (uint64_t)((double)(u.ri_user_time+u.ri_system_time)*time.numer/time.denom);
            r->bytes = u.ri_phys_footprint;
            r->hasUsage = 1;
        }
    }
    free(list);
    return rows;
}

// Revalidate the exact selected process at the point of dispatch. Never use
// process groups, privilege elevation or a signal selected by a command line.
int mm_target(int32_t pid, uint64_t start, const char *path, int signalNumber) {
    if (pid <= 1 || pid == getpid() || !start || !path || path[0] != '/' ||
        (signalNumber != 0 && signalNumber != SIGTERM && signalNumber != SIGKILL)) return EINVAL;
    char current[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(pid, current, sizeof(current)) <= 0) return errno ?: ESRCH;
    if (strcmp(path,current)) return ESTALE;
    struct proc_bsdinfo b = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof(b)) != sizeof(b)) return errno ?: ESRCH;
    if (b.pbi_pid != (uint32_t)pid || b.pbi_start_tvsec*1000000ULL + b.pbi_start_tvusec != start ||
        b.pbi_status == SZOMB) return ESRCH;
    if (getuid() == 0 || b.pbi_uid != getuid() || b.pbi_ruid != getuid()) return EPERM;
    if (!signalNumber) return 0;
    return kill(pid, signalNumber) == 0 ? 0 : errno;
}

int mm_pressure(void) {
    int level = 0; size_t len = sizeof(level);
    return sysctlbyname("kern.memorystatus_vm_pressure_level",&level,&len,NULL,0)==0 ? level : 0;
}

// Query device state only. Never create a capture session, tap or input stream.
int mm_camera(void) {
    CMIOObjectPropertyAddress a = {kCMIOHardwarePropertyDevices,kCMIOObjectPropertyScopeGlobal,kCMIOObjectPropertyElementMain};
    UInt32 size = 0, used = 0;
    if (CMIOObjectGetPropertyDataSize(kCMIOObjectSystemObject,&a,0,NULL,&size) || !size || size>65536) return -1;
    CMIODeviceID *devices = malloc(size);
    if (!devices) return -1;
    int state = -1;
    if (CMIOObjectGetPropertyData(kCMIOObjectSystemObject,&a,0,NULL,size,&used,devices)==0) {
        a.mSelector = kCMIODevicePropertyDeviceIsRunningSomewhere;
        for (UInt32 i=0;i<used/sizeof(*devices);i++) {
            UInt32 value=0, got=0;
            if (!CMIOObjectGetPropertyData(devices[i],&a,0,NULL,sizeof(value),&got,&value)) {
                if (value) { state=1; break; }
                state=0;
            }
        }
    }
    free(devices);
    return state;
}

static int audioRead(AudioObjectID id, UInt32 prop, UInt32 scope, void *data, UInt32 *size) {
    AudioObjectPropertyAddress a = {prop,scope,kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(id,&a,0,NULL,size,data)==noErr;
}
int mm_inputs(MMInput *output, int capacity) {
    const UInt32 global = kAudioObjectPropertyScopeGlobal;
    AudioObjectPropertyAddress a = {kAudioHardwarePropertyProcessObjectList,global,kAudioObjectPropertyElementMain};
    UInt32 size=0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&a,0,NULL,&size) || size>1048576) return -1;
    if (!size) return 0;
    AudioObjectID *list = malloc(size);
    if (!list) return -1;
    if (!audioRead(kAudioObjectSystemObject,a.mSelector,global,list,&size)) { free(list); return -1; }
    int count=0, readCount=0;
    for (UInt32 i=0;i<size/sizeof(*list) && count<capacity;i++) {
        UInt32 active=0,n=sizeof(active);
        if (!audioRead(list[i],kAudioProcessPropertyIsRunningInput,global,&active,&n)) continue;
        readCount++;
        if (!active) continue;
        MMInput item = {-1,0}; n=sizeof(item.pid);
        if (!audioRead(list[i],kAudioProcessPropertyPID,global,&item.pid,&n)) item.pid=-1;
        AudioObjectID devices[32]; n=sizeof(devices);
        if (audioRead(list[i],kAudioProcessPropertyDevices,kAudioObjectPropertyScopeInput,devices,&n) && n==sizeof(AudioObjectID)) {
            UInt32 type=0; n=sizeof(type);
            if (audioRead(devices[0],kAudioDevicePropertyTransportType,global,&type,&n))
                item.microphone = type==kAudioDeviceTransportTypeBuiltIn;
        }
        output[count++]=item;
    }
    free(list);
    return readCount ? count : -1;
}

static void copyField(CFDictionaryRef info, CFStringRef key, char *out, size_t capacity) {
    CFTypeRef field = CFDictionaryGetValue(info,key);
    if (field && CFGetTypeID(field)==CFStringGetTypeID())
        CFStringGetCString(field,out,capacity,kCFStringEncodingUTF8);
}
static int meets(SecStaticCodeRef code, CFStringRef rule) {
    SecRequirementRef req=NULL;
    if (SecRequirementCreateWithString(rule,0,&req)) return 0;
    // Check signing identity, not the integrity of the entire bundle or notarization.
    OSStatus result=SecStaticCodeCheckValidity(code,kSecCSBasicValidateOnly|kSecCSNoNetworkAccess,req);
    CFRelease(req);
    return result==errSecSuccess;
}
MMSigner mm_identity(const char *path) {
    MMSigner s={0};
    CFURLRef url=CFURLCreateFromFileSystemRepresentation(NULL,(const UInt8 *)path,strlen(path),false);
    if (!url) return s;
    SecStaticCodeRef code=NULL;
    if (SecStaticCodeCreateWithPath(url,0,&code)==errSecSuccess) {
        CFDictionaryRef info=NULL;
        if (SecCodeCopySigningInformation(code,kSecCSSigningInformation,&info)==errSecSuccess && info) {
            copyField(info,kSecCodeInfoTeamIdentifier,s.team,sizeof(s.team));
            copyField(info,kSecCodeInfoIdentifier,s.identifier,sizeof(s.identifier));
            if (CFDictionaryContainsKey(info,kSecCodeInfoCertificates)) {
                s.apple=meets(code,CFSTR("anchor apple"));
                s.signedTeam=s.team[0] && (s.apple || meets(code,CFSTR("anchor apple generic")));
            }
            CFRelease(info);
        }
        CFRelease(code);
    }
    CFRelease(url);
    return s;
}
