#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t pid, parent;
    uint32_t uid;
    uint64_t startUS, cpuNS, bytes;
    int hasUsage;
    char name[64];
    char path[4096];
} MMTask;

MMTask *mm_tasks(size_t *count);
int mm_single_task(int32_t pid, MMTask *result);
int mm_feed_open(const char *path);
int mm_feed_accept(int listener,int32_t pid);
const char *mm_path(const MMTask *);
const char *mm_name(const MMTask *);
int mm_camera(void); // -1 unavailable, 0 no observed use, 1 running
typedef struct { int32_t pid; int microphone; } MMInput;
int mm_inputs(MMInput *output, int capacity);
int mm_pressure(void);
int mm_target(int32_t pid, uint64_t start, const char *path, int signalNumber);
typedef struct {
    int apple, signedTeam;
    char team[128];
    char identifier[512];
} MMSigner;
MMSigner mm_identity(const char *path);
const char *mm_team(const MMSigner *);
const char *mm_identifier(const MMSigner *);
