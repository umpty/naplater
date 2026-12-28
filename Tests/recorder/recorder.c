// Stands between the guard and macOS in the tests. What the guard sends to the kernel about the lid is written down and
// passed on. A request to sleep is only written down. The Mac has a lid, a battery and a lock as files say.
#include <CoreGraphics/CoreGraphics.h>
#include <OpenDirectory/OpenDirectory.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/pwr_mgt/IOPMLibDefs.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int stage(const char *name, int flags) {
  const char *folder = getenv("NAPLATER_STAGE");
  char path[512];
  if (!folder) folder = "/tmp/naplater-stage";
  if (snprintf(path, sizeof path, "%s/%s", folder, name) >= (int)sizeof path) return -1;
  return open(path, flags | O_CLOEXEC, 0600);
}

// Programs that the guard starts, such as launchctl, may not be able to load this.
__attribute__((constructor)) static void stay_here(void) { unsetenv("DYLD_INSERT_LIBRARIES"); }

static int is_there(const char *name) {
  int file = stage(name, O_RDONLY);
  if (file < 0) return 0;
  close(file);
  return 1;
}

static void note(const char *word) {
  int file = stage("record", O_WRONLY | O_CREAT | O_APPEND);
  if (file < 0) return;
  char line[64];
  int length = snprintf(line, sizeof line, "%d %s\n", getpid(), word);
  if (write(file, line, (size_t)length) != length) abort();
  close(file);
}

static kern_return_t call(
    mach_port_t connection, uint32_t selector, const uint64_t *input, uint32_t inputs,
    uint64_t *output, uint32_t *outputs) {
  kern_return_t result =
      IOConnectCallScalarMethod(connection, selector, input, inputs, output, outputs);
  if (selector == kPMSetClamshellSleepState && inputs == 1) {
    note(result != kIOReturnSuccess ? "refused" : input[0] ? "hold" : "let go");
  }
  return result;
}

static IOReturn sleep_now(io_connect_t connection) {
  (void)connection;
  note("sleep");
  return kIOReturnSuccess;
}

static CFTypeRef property(
    io_registry_entry_t entry, CFStringRef key, CFAllocatorRef allocator, IOOptionBits options) {
  if (CFEqual(key, CFSTR("AppleClamshellState"))) {
    return CFRetain(is_there("closed") ? kCFBooleanTrue : kCFBooleanFalse);
  }
  return IORegistryEntryCreateCFProperty(entry, key, allocator, options);
}

static CFArrayRef sources(CFTypeRef blob) {
  (void)blob;
  const void *battery = CFSTR("battery");
  return CFArrayCreate(NULL, &battery, 1, &kCFTypeArrayCallBacks);
}

static CFDictionaryRef describe(CFTypeRef blob, CFTypeRef source) {
  (void)blob;
  (void)source;
  static CFDictionaryRef description;
  char digits[8] = "80";
  int file = stage("battery", O_RDONLY);
  if (file >= 0) {
    ssize_t length = read(file, digits, sizeof digits - 1);
    digits[length > 0 ? length : 0] = 0;
    close(file);
  }
  int level = atoi(digits), most = 100;
  CFNumberRef now = CFNumberCreate(NULL, kCFNumberIntType, &level);
  CFNumberRef full = CFNumberCreate(NULL, kCFNumberIntType, &most);
  const void *keys[] = {
      CFSTR(kIOPSTypeKey), CFSTR(kIOPSIsPresentKey), CFSTR(kIOPSPowerSourceStateKey),
      CFSTR(kIOPSCurrentCapacityKey), CFSTR(kIOPSMaxCapacityKey)};
  const void *values[] = {
      CFSTR(kIOPSInternalBatteryType), kCFBooleanTrue, CFSTR(kIOPSBatteryPowerValue), now, full};
  if (description) CFRelease(description);
  description = CFDictionaryCreate(
      NULL, keys, values, 5, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFRelease(now);
  CFRelease(full);
  return description;
}

static CFDictionaryRef session(void) {
  if (is_there("real")) return CGSessionCopyCurrentDictionary();
  // The file says in how many seconds the password counts.
  char digits[16] = "";
  int file = stage("locked", O_RDONLY);
  if (file < 0) return CFDictionaryCreate(NULL, NULL, NULL, 0, NULL, NULL);
  ssize_t length = read(file, digits, sizeof digits - 1);
  digits[length > 0 ? length : 0] = 0;
  close(file);
  static time_t start;
  if (!start) start = time(NULL);
  long long moment = (long long)start + atoll(digits);
  CFNumberRef number = CFNumberCreate(NULL, kCFNumberLongLongType, &moment);
  const void *keys[] = {CFSTR("CGSSessionScreenIsLocked"), CFSTR("CGSSessionScreenLockedTime")};
  const void *values[] = {kCFBooleanTrue, number};
  CFDictionaryRef answer = CFDictionaryCreate(
      NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFRelease(number);
  return answer;
}

static CFTimeInterval unused(CGEventSourceStateID state, CGEventType type) {
  char digits[16] = "";
  int file = stage("unused", O_RDONLY);
  if (file < 0) return CGEventSourceSecondsSinceLastEventType(state, type);
  ssize_t length = read(file, digits, sizeof digits - 1);
  digits[length > 0 ? length : 0] = 0;
  close(file);
  return atof(digits);
}

// The account has a password, unless a file says that it has none.
static CFArrayRef values(ODRecordRef record, ODAttributeType attribute, CFErrorRef *error) {
  if (is_there("real")) return ODRecordCopyValues(record, attribute, error);
  if (is_there("open")) return NULL;
  const void *words[] = {CFSTR(";ShadowHash;"), CFSTR(";SecureToken;")};
  return CFArrayCreate(NULL, words, 2, &kCFTypeArrayCallBacks);
}

// FileVault is on, unless a file says that it is off.
static int spawn(
    pid_t *process, const char *path, const posix_spawn_file_actions_t *actions,
    const posix_spawnattr_t *attributes, char *const arguments[], char *const environment[]) {
  if (strcmp(path, "/usr/bin/fdesetup") || is_there("real")) {
    return posix_spawn(process, path, actions, attributes, arguments, environment);
  }
  char *const words[] = {"echo", is_there("unencrypted") ? "false" : "true", NULL};
  return posix_spawn(process, "/bin/echo", actions, attributes, words, environment);
}

static CGError displays(uint32_t most, CGDirectDisplayID *list, uint32_t *count) {
  if (is_there("displays")) return CGGetOnlineDisplayList(most, list, count);
  *count = 0;
  return kCGErrorSuccess;
}

#define REPLACE(name, original)                                               \
  __attribute__((used, section("__DATA,__interpose"))) static const struct { \
    const void *with, *what;                                                  \
  } name##_entry = {(const void *)name, (const void *)original}

REPLACE(call, IOConnectCallScalarMethod);
REPLACE(sleep_now, IOPMSleepSystem);
REPLACE(property, IORegistryEntryCreateCFProperty);
REPLACE(sources, IOPSCopyPowerSourcesList);
REPLACE(describe, IOPSGetPowerSourceDescription);
REPLACE(session, CGSessionCopyCurrentDictionary);
REPLACE(unused, CGEventSourceSecondsSinceLastEventType);
REPLACE(values, ODRecordCopyValues);
REPLACE(spawn, posix_spawn);
REPLACE(displays, CGGetOnlineDisplayList);
