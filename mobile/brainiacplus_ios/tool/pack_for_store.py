#!/usr/bin/env python3
"""Puts together the iPad app for App Store Connect from two halves.

- the .app that `xtool dev build -c release` leaves on Linux (the program and
  its Swift resources);
- the parts only Apple's compilers make, collected once on a Mac by the
  trial workflow: icon catalog, MLX's Metal shaders, and the Info.plist that
  Xcode generates from project.yml.

It signs nothing and talks to nobody: it writes `Payload/<app>` and
`entitlements.plist`, then lists what is in the package and stops at the
first thing that is missing.

    pack_for_store.py --app <built.app> --parts <artifact>/app \
        --platform <iPhoneOS.platform> --xcode <Xcode.app> \
        --profile <app store.mobileprovision> \
        --version 1.0 --build 32.1 --out <new folder>
"""
import argparse
import pathlib
import plistlib
import shutil
import struct
import subprocess
import sys

MAGIC_64 = 0xFEEDFACF
LC_BUILD_VERSION = 0x32
PLATFORM_IOS = 2
WANTED = ("com.apple.developer.kernel.increased-memory-limit",)


def stop(text):
    sys.exit(f"pack_for_store: {text}")


def packed(version):
    major, minor, patch = (list(map(int, version.split("."))) + [0, 0])[:3]
    return major << 16 | minor << 8 | patch


def readable(value):
    return f"{value >> 16}.{value >> 8 & 255}.{value & 255}"


def declare_sdk(program, sdk):
    """Writes in the program the SDK it was really compiled with.

    The Swift linker on Linux repeats the minimum system there (17.0).
    """
    data = bytearray(program.read_bytes())
    if len(data) < 32 or struct.unpack_from("<I", data)[0] != MAGIC_64:
        stop(f"{program.name} is not a single arm64 program")
    count = struct.unpack_from("<I", data, 16)[0]
    at = 32
    for _ in range(count):
        command, size = struct.unpack_from("<II", data, at)
        if command == LC_BUILD_VERSION:
            platform, least, was = struct.unpack_from("<III", data, at + 8)
            if platform != PLATFORM_IOS:
                stop(f"{program.name} is for platform {platform}, not iOS")
            struct.pack_into("<I", data, at + 16, packed(sdk))
            program.write_bytes(data)
            return readable(least), readable(was)
        at += size
    stop(f"{program.name} does not say which system it is for")


def load(path):
    with open(path, "rb") as file:
        return plistlib.load(file)


def entitlements(profile, bundle):
    """What the profile grants, narrowed to this app and to what it asks."""
    text = subprocess.run(
        ["openssl", "smime", "-verify", "-noverify", "-inform", "der", "-in", str(profile)],
        check=True, capture_output=True).stdout
    data = plistlib.loads(text)
    given = data["Entitlements"]
    team = data["TeamIdentifier"][0]
    if data.get("ProvisionedDevices") or data.get("ProvisionsAllDevices") or given.get("get-task-allow"):
        stop("this is not an App Store profile")
    name = f"{team}.{bundle}"
    if given["application-identifier"] not in (name, f"{team}.*"):
        stop("the profile belongs to another app")
    wanted = {
        "application-identifier": name,
        "com.apple.developer.team-identifier": team,
        "get-task-allow": False,
    }
    if given.get("beta-reports-active"):
        wanted["beta-reports-active"] = True
    for key in WANTED:
        if key not in given:
            stop(f"the profile does not grant {key}")
        wanted[key] = given[key]
    return wanted


def main():
    ask = argparse.ArgumentParser()
    for name in ("app", "parts", "platform", "xcode", "out"):
        ask.add_argument(f"--{name}", type=pathlib.Path, required=True)
    ask.add_argument("--profile", type=pathlib.Path)
    ask.add_argument("--version", required=True)
    ask.add_argument("--build", required=True)
    args = ask.parse_args()

    if args.out.exists():
        stop(f"{args.out} already exists")
    app = args.out / "Payload" / args.app.name
    shutil.copytree(args.app, app)

    built = load(app / "Info.plist")
    info = load(args.parts / "Info.plist")
    if info["CFBundleIdentifier"] != built["CFBundleIdentifier"]:
        stop("the two halves are of different apps")
    if info["MinimumOSVersion"] != built["MinimumOSVersion"]:
        stop("the two halves want different systems")

    # The Mac's half: everything but its Info.plist and the pictures, which
    # the Swift bundle already carries.
    icons = sorted(p for p in args.parts.glob("AppIcon*.png"))
    shaders = args.parts / "mlx-swift_Cmlx.bundle"
    for part in [args.parts / "Assets.car", args.parts / "Licenze.txt", *icons]:
        if not part.is_file():
            stop(f"{part.name} is missing from the Mac's half")
        shutil.copy2(part, app / part.name)
    if not icons:
        stop("the Mac's half has no icons")
    if not (shaders / "default.metallib").is_file():
        stop("the Mac's half has no Metal shaders")
    shutil.copytree(shaders, app / shaders.name, dirs_exist_ok=True)
    if not (app / "PrivacyInfo.xcprivacy").is_file():
        stop("the app has no PrivacyInfo.xcprivacy: rebuild it")

    # Which SDK the app was compiled with, read from the SDK itself. The
    # build machine is left out: there was no Mac.
    sdk = load(args.platform / "Info.plist")["Version"]
    sdk_build = load(args.platform / "version.plist")["ProductBuildVersion"]
    xcode = load(args.xcode / "Contents" / "Info.plist")
    xcode_build = load(args.xcode / "Contents" / "version.plist")["ProductBuildVersion"]
    for key in [k for k in info if k.startswith("DT")] + ["BuildMachineOSBuild"]:
        info.pop(key, None)
    tools = {
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "DTCompiler": "com.apple.compilers.llvm.clang.1_0",
        "DTPlatformBuild": sdk_build,
        "DTPlatformName": "iphoneos",
        "DTPlatformVersion": sdk,
        "DTSDKBuild": sdk_build,
        "DTSDKName": f"iphoneos{sdk}",
        "DTXcode": xcode["DTXcode"],
        "DTXcodeBuild": xcode_build,
    }
    info.update({
        "CFBundleExecutable": built["CFBundleExecutable"],
        "CFBundleShortVersionString": args.version,
        "CFBundleVersion": args.build,
        **tools,
    })
    loose = [k for k, v in info.items() if "$(" in str(v)]
    if loose:
        stop(f"Info.plist still has blanks to fill: {', '.join(loose)}")
    with open(app / "Info.plist", "wb") as file:
        plistlib.dump(info, file, fmt=plistlib.FMT_BINARY)

    # SwiftPM on Linux stamps its own bundles with placeholder tools (DTXcode
    # 10989). The shaders' bundle keeps its own: a Mac really made it.
    for bundle in app.glob("*.bundle"):
        plist = bundle / "Info.plist"
        if bundle.name == shaders.name or not plist.is_file():
            continue
        inner = {k: v for k, v in load(plist).items() if not k.startswith("DT") and k != "BuildMachineOSBuild"}
        with open(plist, "wb") as file:
            plistlib.dump({**inner, **tools}, file, fmt=plistlib.FMT_BINARY)

    least, was = declare_sdk(app / info["CFBundleExecutable"], sdk)
    if least.split(".")[:2] != info["MinimumOSVersion"].split(".")[:2]:
        stop(f"the program wants iOS {least}, the Info.plist {info['MinimumOSVersion']}")

    if args.profile:
        shutil.copy2(args.profile, app / "embedded.mobileprovision")
        with open(args.out / "entitlements.plist", "wb") as file:
            plistlib.dump(entitlements(args.profile, info["CFBundleIdentifier"]), file)

    print(f"{app.name} {args.version} ({args.build}), iOS {least} and later, SDK {was} -> {sdk}")
    for key in sorted(k for k in info if k.startswith(("DT", "CFBundleIcon", "UISupported", "UIDevice", "UILaunch"))):
        print(f"  {key} = {info[key]}")
    mine = {p.relative_to(app).as_posix() for p in app.rglob("*") if p.is_file()}
    macs = {p.relative_to(args.parts).as_posix() for p in args.parts.rglob("*") if p.is_file()}
    print("only on the Mac:", *sorted(macs - mine)[:40])
    print("only here:", *sorted(mine - macs)[:40])


if __name__ == "__main__":
    main()
