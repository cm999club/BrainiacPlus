#ifndef RUNNER_CRASH_REPORT_H_
#define RUNNER_CRASH_REPORT_H_

// When the app falls, Windows only closes its window. From here on it also
// leaves %USERPROFILE%\.brainiac\logs\crash-<date>-<process>.txt: the error
// and the functions that led to it, as program file + offset (the names come
// from the .pdb of that build). No memory and no text of the person's, so it
// can be sent to who has to read it.
void InstallCrashReport();

#endif  // RUNNER_CRASH_REPORT_H_
