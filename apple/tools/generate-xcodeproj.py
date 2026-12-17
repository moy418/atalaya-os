#!/usr/bin/env python3
"""Writes apple/Atalaya.xcodeproj/project.pbxproj (Mac host, iPhone/iPad viewer, Apple TV viewer).

The project is committed, so nobody needs this script or XcodeGen to build. Run it again after adding or
removing source files:  python3 apple/tools/generate-xcodeproj.py
IDs are derived from paths, so the output is stable.
"""
import hashlib
from pathlib import Path

APPLE = Path(__file__).resolve().parent.parent
ROOT = APPLE.parent


def oid(*parts):
    return hashlib.sha1("/".join(parts).encode()).hexdigest()[:24].upper()


def files(base, rel_from_apple):
    """All files under base (a Path), as paths relative to apple/."""
    out = []
    for p in sorted(base.rglob("*")):
        if p.is_dir():
            continue
        if any(part.endswith(".xcassets") for part in p.relative_to(base).parts[:-1]):
            continue
        out.append(p)
    # asset catalogs as single entries
    out += sorted(base.rglob("*.xcassets"))
    return sorted(set(out))


def ftype(p):
    s = p.suffix
    return {".swift": "sourcecode.swift", ".h": "sourcecode.c.h", ".plist": "text.plist.xml",
            ".xcassets": "folder.assetcatalog", ".entitlements": "text.plist.entitlements",
            ".xcconfig": "text.xcconfig"}.get(s, "text")


TARGETS = [
    dict(name="AtalayaHost", platform="macosx", roots=[ROOT / "host-mac/Host"], extra=[],
         product="Atalaya", bundle="host",
         settings={"SDKROOT": "macosx", "MACOSX_DEPLOYMENT_TARGET": "14.0",
                   "INFOPLIST_FILE": "../host-mac/Host/Info.plist",
                   "CODE_SIGN_ENTITLEMENTS": "../host-mac/Host/AtalayaHost.entitlements",
                   "SWIFT_OBJC_BRIDGING_HEADER": "../host-mac/Host/Display/Bridging-Header.h",
                   "ENABLE_HARDENED_RUNTIME": "YES", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                   "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks",
                   "COMBINE_HIDPI_IMAGES": "YES"}),
    dict(name="AtalayaViewer", platform="iphoneos", roots=[APPLE / "Viewer"], extra=[],
         product="Atalaya", bundle="viewer",
         settings={"SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "1,2",
                   "INFOPLIST_FILE": "Viewer/Info.plist", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                   "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"}),
    dict(name="AtalayaTV", platform="appletvos", roots=[APPLE / "TV"], extra=[APPLE / "Viewer/Audio/AudioPlayer.swift"],
         product="Atalaya", bundle="tv",
         settings={"SDKROOT": "appletvos", "TVOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "3",
                   "INFOPLIST_FILE": "TV/Info.plist",
                   "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"}),
]


def rel(p):
    return Path(p).resolve().relative_to(APPLE.resolve()) if str(Path(p).resolve()).startswith(str(APPLE.resolve())) \
        else Path("..") / Path(p).resolve().relative_to(ROOT.resolve())


def q(v):
    v = str(v)
    if v and all(c.isalnum() or c in "._/" for c in v):
        return v
    return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    objs = {}
    fileref = {}

    def add_ref(p):
        r = str(rel(p))
        if r not in fileref:
            i = oid("ref", r)
            fileref[r] = i
            objs[i] = {"isa": "PBXFileReference", "lastKnownFileType": ftype(Path(r)),
                       "name": Path(r).name, "path": r, "sourceTree": "SOURCE_ROOT"}
        return fileref[r]

    xcconfig = add_ref(APPLE / "Config/Base.xcconfig")
    pkg = oid("pkg", "AtalayaKit")
    objs[pkg] = {"isa": "XCLocalSwiftPackageReference", "relativePath": "Packages/AtalayaKit"}

    target_ids, product_ids, groups_children = [], [], []
    for t in TARGETS:
        n = t["name"]
        srcs, res = [], []
        all_files = []
        for r in t["roots"]:
            all_files += files(r, None)
        all_files += t["extra"]
        child_refs = []
        for f in all_files:
            ref = add_ref(f)
            if f not in t["extra"]:   # a shared file stays in its own folder's group only
                child_refs.append(ref)
            if f.suffix == ".swift":
                srcs.append(ref)
            elif f.suffix == ".xcassets":
                res.append(ref)
        grp = oid("group", n)
        objs[grp] = {"isa": "PBXGroup", "children": child_refs, "name": n, "sourceTree": "<group>"}
        groups_children.append(grp)

        def phase(kind, refs):
            pid = oid("phase", n, kind)
            bfs = []
            for r in refs:
                b = oid("bf", n, kind, r)
                objs[b] = {"isa": "PBXBuildFile", "fileRef": r}
                bfs.append(b)
            objs[pid] = {"isa": kind, "buildActionMask": "2147483647", "files": bfs,
                         "runOnlyForDeploymentPostprocessing": "0"}
            return pid

        dep = oid("dep", n)
        objs[dep] = {"isa": "XCSwiftPackageProductDependency", "package": pkg, "productName": "AtalayaKit"}
        fw_bf = oid("bf", n, "fw")
        objs[fw_bf] = {"isa": "PBXBuildFile", "productRef": dep}
        fw = oid("phase", n, "fw")
        objs[fw] = {"isa": "PBXFrameworksBuildPhase", "buildActionMask": "2147483647", "files": [fw_bf],
                    "runOnlyForDeploymentPostprocessing": "0"}
        phases = [phase("PBXSourcesBuildPhase", srcs), fw, phase("PBXResourcesBuildPhase", res)]

        prod = oid("product", n)
        objs[prod] = {"isa": "PBXFileReference", "explicitFileType": "wrapper.application", "includeInIndex": "0",
                      "path": n + ".app", "sourceTree": "BUILT_PRODUCTS_DIR"}
        product_ids.append(prod)

        cfgs = []
        for c in ("Debug", "Release"):
            cid = oid("cfg", n, c)
            s = {"PRODUCT_NAME": t["product"], "PRODUCT_BUNDLE_IDENTIFIER": "$(ATALAYA_BUNDLE_PREFIX)." + t["bundle"],
                 "SWIFT_VERSION": "5.0", "CODE_SIGN_STYLE": "Automatic", "GENERATE_INFOPLIST_FILE": "NO",
                 "CURRENT_PROJECT_VERSION": "$(CURRENT_PROJECT_VERSION)", "MARKETING_VERSION": "$(MARKETING_VERSION)"}
            s.update(t["settings"])
            objs[cid] = {"isa": "XCBuildConfiguration", "baseConfigurationReference": xcconfig,
                         "buildSettings": s, "name": c}
            cfgs.append(cid)
        cl = oid("cfglist", n)
        objs[cl] = {"isa": "XCConfigurationList", "buildConfigurations": cfgs,
                    "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Release"}

        tid = oid("target", n)
        objs[tid] = {"isa": "PBXNativeTarget", "buildConfigurationList": cl, "buildPhases": phases,
                     "buildRules": [], "dependencies": [], "name": n, "packageProductDependencies": [dep],
                     "productName": n, "productReference": prod, "productType": "com.apple.product-type.application"}
        target_ids.append(tid)

    products = oid("group", "Products")
    objs[products] = {"isa": "PBXGroup", "children": product_ids, "name": "Products", "sourceTree": "<group>"}
    config_grp = oid("group", "Config")
    objs[config_grp] = {"isa": "PBXGroup", "children": [xcconfig], "name": "Config", "sourceTree": "<group>"}
    main_grp = oid("group", "main")
    objs[main_grp] = {"isa": "PBXGroup", "children": [config_grp] + groups_children + [products], "sourceTree": "<group>"}

    pcfgs = []
    common = {"ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
              "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "SWIFT_VERSION": "5.0"}
    for c in ("Debug", "Release"):
        cid = oid("pcfg", c)
        s = dict(common)
        if c == "Debug":
            s.update({"DEBUG_INFORMATION_FORMAT": "dwarf", "ONLY_ACTIVE_ARCH": "YES", "ENABLE_TESTABILITY": "YES",
                      "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
                      "GCC_OPTIMIZATION_LEVEL": "0"})
        else:
            s.update({"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule",
                      "SWIFT_OPTIMIZATION_LEVEL": "-O"})
        objs[cid] = {"isa": "XCBuildConfiguration", "baseConfigurationReference": xcconfig, "buildSettings": s,
                     "name": c}
        pcfgs.append(cid)
    pcl = oid("pcfglist")
    objs[pcl] = {"isa": "XCConfigurationList", "buildConfigurations": pcfgs,
                 "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Release"}
    proj = oid("project")
    objs[proj] = {"isa": "PBXProject", "attributes": {"BuildIndependentTargetsInParallel": "1",
                                                      "LastUpgradeCheck": "1600"},
                  "buildConfigurationList": pcl, "compatibilityVersion": "Xcode 14.0", "developmentRegion": "en",
                  "hasScannedForEncodings": "0", "knownRegions": ["en", "Base"], "mainGroup": main_grp,
                  "packageReferences": [pkg], "productRefGroup": products, "projectDirPath": "",
                  "projectRoot": "", "targets": target_ids}

    def fmt(v, ind):
        pad = "\t" * ind
        if isinstance(v, dict):
            inner = "".join(f"{pad}\t{q(k)} = {fmt(v[k], ind + 1)};\n" for k in sorted(v, key=lambda k: (k != "isa", k)))
            return "{\n" + inner + pad + "}"
        if isinstance(v, list):
            inner = "".join(f"{pad}\t{fmt(x, ind + 1)},\n" for x in v)
            return "(\n" + inner + pad + ")"
        return q(v)

    lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 56;",
             "\tobjects = {"]
    for k in sorted(objs):
        lines.append(f"\t\t{k} = {fmt(objs[k], 2)};")
    lines += ["\t};", f"\trootObject = {proj};", "}", ""]
    out = APPLE / "Atalaya.xcodeproj/project.pbxproj"
    out.parent.mkdir(exist_ok=True)
    out.write_text("\n".join(lines))
    schemes = out.parent / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    for t in TARGETS:
        n = t["name"]
        ref = f'''<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{oid("target", n)}"
               BuildableName = "{n}.app" BlueprintName = "{n}" ReferencedContainer = "container:Atalaya.xcodeproj">
            </BuildableReference>'''
        (schemes / f"{n}.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES"
            buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
            {ref}
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
''')
    print("wrote", out.relative_to(ROOT), len(objs), "objects, and", len(TARGETS), "shared schemes")


if __name__ == "__main__":
    main()
