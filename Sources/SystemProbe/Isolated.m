#include "SystemProbe.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/proc.h>
#include <sys/stat.h>
#include <libproc.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>

// Capture PID identity on both sides of the path lookup. This query does
// not enumerate apps, windows, descriptors or other PIDs.
int mm_single_task(int32_t pid, MMTask *result) {
    if (!result || pid <= 1) return 0;
    struct proc_bsdinfo a = {0}, b = {0};
    memset(result,0,sizeof(*result));
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO,0,&a,sizeof(a)) != sizeof(a) ||
        proc_pidpath(pid,result->path,sizeof(result->path)) <= 0 ||
        proc_pidinfo(pid, PROC_PIDTBSDINFO,0,&b,sizeof(b)) != sizeof(b)) return 0;
    if (a.pbi_pid != (uint32_t)pid || b.pbi_pid != a.pbi_pid || b.pbi_status == SZOMB ||
        b.pbi_start_tvsec != a.pbi_start_tvsec || b.pbi_start_tvusec != a.pbi_start_tvusec ||
        b.pbi_uid != a.pbi_uid || !b.pbi_start_tvsec || result->path[0] != '/') return 0;
    result->pid = pid;
    result->parent = b.pbi_ppid;
    result->uid = b.pbi_uid;
    result->startUS = b.pbi_start_tvsec*1000000ULL + b.pbi_start_tvusec;
    return 1;
}

// Local opt-in channel inside a new private directory. No TCP listener.
int mm_feed_open(const char *path) {
    struct sockaddr_un addr = {0};
    if (!path || strlen(path) >= sizeof(addr.sun_path)) return -1;
    addr.sun_family = AF_UNIX;
    addr.sun_len = sizeof(addr);
    strlcpy(addr.sun_path, path, sizeof(addr.sun_path));
    int fd = socket(AF_UNIX,SOCK_STREAM,0);
    if (fd < 0) return -1;
    if (fcntl(fd,F_SETFD,FD_CLOEXEC) == -1 || fcntl(fd,F_SETFL,O_NONBLOCK) == -1 ||
        bind(fd,(struct sockaddr *)&addr,sizeof(addr)) || chmod(path,0600) || listen(fd,4)) {
        close(fd);
        return -1;
    }
    return fd;
}

int mm_feed_accept(int listener,int32_t pid) {
    if (pid <= 1) return -1;
    int fd = accept(listener,NULL,NULL);
    if (fd < 0) return errno == EAGAIN || errno == EINTR ? -2 : -1;
    pid_t peer = 0;
    socklen_t len = sizeof(peer);
    uid_t uid;
    gid_t gid;
    // Reject an unrelated connector before reading even a length byte.
    if (fcntl(fd,F_SETFD,FD_CLOEXEC) == -1 || fcntl(fd,F_SETFL,O_NONBLOCK) == -1 ||
        getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&peer,&len) || len != sizeof(peer) || peer != pid ||
        getpeereid(fd,&uid,&gid) || uid != getuid()) {
        close(fd);
        return -3;
    }
    return fd;
}
