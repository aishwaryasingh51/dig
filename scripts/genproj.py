#!/usr/bin/env python3
"""Generate dig.xcodeproj.

Uses PBXFileSystemSynchronizedRootGroup (Xcode 16+) so the App/ folder is
tracked as a folder rather than an enumerated file list — new Swift files are
picked up without touching the project file.
"""
import hashlib, pathlib, sys

ROOT = pathlib.Path(sys.argv[1])


def oid(*parts):
    """Stable 24-char hex id derived from a name, so regeneration is a no-op."""
    return hashlib.sha256("::".join(parts).encode()).hexdigest()[:24].upper()


APP = oid("target", "dig")
PROJECT = oid("project")
MAIN_GROUP = oid("group", "main")
PRODUCTS_GROUP = oid("group", "products")
APP_SYNC_GROUP = oid("group", "sync", "App")
APP_PRODUCT = oid("product", "dig.app")
SOURCES_PHASE = oid("phase", "sources")
FRAMEWORKS_PHASE = oid("phase", "frameworks")
RESOURCES_PHASE = oid("phase", "resources")
PKG_REF = oid("pkg", "DigKit")
PKG_PRODUCT = oid("pkgproduct", "DigKit")
PKG_BUILD_FILE = oid("buildfile", "DigKit")
PROJ_CONFIG_LIST = oid("configlist", "project")
TARGET_CONFIG_LIST = oid("configlist", "target")
PROJ_DEBUG = oid("config", "project", "Debug")
PROJ_RELEASE = oid("config", "project", "Release")
TARGET_DEBUG = oid("config", "target", "Debug")
TARGET_RELEASE = oid("config", "target", "Release")

BUNDLE_ID = "fit.dig.app"

SHARED_PROJECT_SETTINGS = """
				ALWAYS_SEARCH_USER_PATHS = NO;
				ARCHS = arm64;
				ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEAD_CODE_STRIPPING = YES;
				ENABLE_HARDENED_RUNTIME = YES;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = YES;
				EXCLUDED_ARCHS = x86_64;
				GCC_NO_COMMON_BLOCKS = YES;
				LOCALIZATION_PREFERS_STRING_CATALOGS = YES;
				MACOSX_DEPLOYMENT_TARGET = 26.0;
				SDKROOT = macosx;
				SWIFT_STRICT_CONCURRENCY = complete;
				SWIFT_VERSION = 6.0;
"""

TARGET_SETTINGS = f"""
				ASSETCATALOG_COMPILER_APPICON_NAME = dig;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = App/Resources/dig.entitlements;
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = 1;
				ENABLE_APP_SANDBOX = NO;
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.utilities";
				INFOPLIST_KEY_NSHumanReadableCopyright = "GPL-3.0";
				MARKETING_VERSION = 0.1.0;
				PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
				PRODUCT_NAME = dig;
				SWIFT_EMIT_LOC_STRINGS = YES;
"""

pbx = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 77;
	objects = {{

/* Begin PBXBuildFile section */
		{PKG_BUILD_FILE} /* DigKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {PKG_PRODUCT} /* DigKit */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{APP_PRODUCT} /* dig.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = dig.app; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
		{APP_SYNC_GROUP} /* App */ = {{isa = PBXFileSystemSynchronizedRootGroup; explicitFileTypes = {{}}; explicitFolders = (); path = App; sourceTree = "<group>"; }};
/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
		{FRAMEWORKS_PHASE} = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{PKG_BUILD_FILE} /* DigKit in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{MAIN_GROUP} = {{
			isa = PBXGroup;
			children = (
				{APP_SYNC_GROUP} /* App */,
				{PRODUCTS_GROUP} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{PRODUCTS_GROUP} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{APP_PRODUCT} /* dig.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{APP} /* dig */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget "dig" */;
			buildPhases = (
				{SOURCES_PHASE} /* Sources */,
				{FRAMEWORKS_PHASE} /* Frameworks */,
				{RESOURCES_PHASE} /* Resources */,
			);
			buildRules = ();
			dependencies = ();
			fileSystemSynchronizedGroups = (
				{APP_SYNC_GROUP} /* App */,
			);
			name = dig;
			packageProductDependencies = (
				{PKG_PRODUCT} /* DigKit */,
			);
			productName = dig;
			productReference = {APP_PRODUCT} /* dig.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{PROJECT} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 2660;
				LastUpgradeCheck = 2660;
				TargetAttributes = {{
					{APP} = {{
						CreatedOnToolsVersion = 26.6;
					}};
				}};
			}};
			buildConfigurationList = {PROJ_CONFIG_LIST} /* Build configuration list for PBXProject "dig" */;
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {MAIN_GROUP};
			minimizedProjectReferenceProxies = 1;
			packageReferences = (
				{PKG_REF} /* XCLocalSwiftPackageReference "DigKit" */,
			);
			preferredProjectObjectVersion = 77;
			productRefGroup = {PRODUCTS_GROUP} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{APP} /* dig */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{RESOURCES_PHASE} = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = ();
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{SOURCES_PHASE} = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = ();
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{PROJ_DEBUG} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{SHARED_PROJECT_SETTINGS}				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_TESTABILITY = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
				ONLY_ACTIVE_ARCH = YES;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
			}};
			name = Debug;
		}};
		{PROJ_RELEASE} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{SHARED_PROJECT_SETTINGS}				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				ENABLE_NS_ASSERTIONS = NO;
				MTL_ENABLE_DEBUG_INFO = NO;
				SWIFT_COMPILATION_MODE = wholemodule;
			}};
			name = Release;
		}};
		{TARGET_DEBUG} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{TARGET_SETTINGS}			}};
			name = Debug;
		}};
		{TARGET_RELEASE} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{TARGET_SETTINGS}			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{PROJ_CONFIG_LIST} /* Build configuration list for PBXProject "dig" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{PROJ_DEBUG} /* Debug */,
				{PROJ_RELEASE} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget "dig" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{TARGET_DEBUG} /* Debug */,
				{TARGET_RELEASE} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{PKG_REF} /* XCLocalSwiftPackageReference "DigKit" */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = DigKit;
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{PKG_PRODUCT} /* DigKit */ = {{
			isa = XCSwiftPackageProductDependency;
			productName = DigKit;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {PROJECT} /* Project object */;
}}
"""

proj_dir = ROOT / "dig.xcodeproj"
proj_dir.mkdir(parents=True, exist_ok=True)
(proj_dir / "project.pbxproj").write_text(pbx)

scheme_dir = proj_dir / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
(scheme_dir / "dig.xcscheme").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2660" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{APP}"
               BuildableName = "dig.app"
               BlueprintName = "dig"
               ReferencedContainer = "container:dig.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables></Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{APP}"
            BuildableName = "dig.app"
            BlueprintName = "dig"
            ReferencedContainer = "container:dig.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{APP}"
            BuildableName = "dig.app"
            BlueprintName = "dig"
            ReferencedContainer = "container:dig.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
""")

print(f"wrote {proj_dir}")
