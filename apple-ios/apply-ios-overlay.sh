#!/usr/bin/env bash
set -euo pipefail

# Applies CloudAutoStrm iOS/iPadOS Capacitor native plugins (MobileVLCKit NativePlayer + ExternalPlayer),
# Info.plist permissions, capacitor.config.json packageClassList, Podfile MobileVLCKit dependency,
# Xcode project registration, and CocoaPods installation cleanly into ios/App/.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS_DIR="${ROOT_DIR}/ios/App"
IOS_APP_DIR="${IOS_DIR}/App"
IOS_PROJ="${IOS_DIR}/App.xcodeproj"
IOS_PODFILE="${IOS_DIR}/Podfile"
CAP_CONFIG_JSON="${IOS_APP_DIR}/capacitor.config.json"
OVERLAY_DIR="${ROOT_DIR}/apple-ios"

MOBILE_VLCKIT_VERSION="3.7.5"

if [ ! -d "${IOS_APP_DIR}" ]; then
  echo "Error: ${IOS_APP_DIR} not found. Run 'npx cap add ios' first." >&2
  exit 1
fi

echo "==> Copying NativePlayer (MobileVLCKit) & ExternalPlayer sources into ${IOS_APP_DIR}"
for filename in \
  ExternalPlayerPlugin.swift \
  ExternalPlayerPlugin.m \
  NativePlayerPlugin.swift \
  NativePlayerPlugin.m \
  VLCPlayerViewController.swift; do
  cp "${OVERLAY_DIR}/${filename}" "${IOS_APP_DIR}/${filename}"
done

echo "==> Merging Info.plist.patch.xml into ${IOS_APP_DIR}/Info.plist"
python3 - "${IOS_APP_DIR}/Info.plist" "${OVERLAY_DIR}/Info.plist.patch.xml" <<'PYEOF'
import plistlib
import sys
from pathlib import Path

target_path = Path(sys.argv[1])
patch_path = Path(sys.argv[2])

with target_path.open("rb") as f:
    target = plistlib.load(f)
with patch_path.open("rb") as f:
    patch = plistlib.load(f)

for key, value in patch.items():
    if isinstance(value, list) and isinstance(target.get(key), list):
        merged = list(target[key])
        for item in value:
            if item not in merged:
                merged.append(item)
        target[key] = merged
    elif isinstance(value, dict) and isinstance(target.get(key), dict):
        merged = dict(target[key])
        merged.update(value)
        target[key] = merged
    else:
        target[key] = value

with target_path.open("wb") as f:
    plistlib.dump(target, f, fmt=plistlib.FMT_XML, sort_keys=True)
print("Merged Info.plist keys:", ", ".join(sorted(patch.keys())))
PYEOF

if [ -f "${CAP_CONFIG_JSON}" ]; then
  echo "==> Registering local plugins in ${CAP_CONFIG_JSON} packageClassList"
  python3 - "${CAP_CONFIG_JSON}" <<'PYEOF'
import json
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
data = json.loads(cfg_path.read_text(encoding="utf-8"))
pkg_list = data.get("packageClassList")
if not isinstance(pkg_list, list):
    pkg_list = []

for cls in ["ExternalPlayerPlugin", "NativePlayerPlugin"]:
    if cls not in pkg_list:
        pkg_list.append(cls)

data["packageClassList"] = pkg_list
cfg_path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print("Updated packageClassList:", pkg_list)
PYEOF
fi

echo "==> Updating ${IOS_PODFILE} with MobileVLCKit ~> ${MOBILE_VLCKIT_VERSION} and Xcode 15/16 settings"
python3 - "${IOS_PODFILE}" "${MOBILE_VLCKIT_VERSION}" <<'PYEOF'
import re
import sys
from pathlib import Path

podfile_path = Path(sys.argv[1])
vlckit_ver = sys.argv[2]

if not podfile_path.exists():
    raise SystemExit(f"Error: Podfile not found at {podfile_path}")

text = podfile_path.read_text(encoding="utf-8")

# 1. Ensure platform :ios, '14.0' (upgrade if lower than 14.0, or prepend if absent)
platform_match = re.search(r"^[ \t]*platform\s+:ios\s*,\s*['\"](\d+(?:\.\d+)?)['\"]", text, flags=re.MULTILINE)
if platform_match:
    current_ver = float(platform_match.group(1))
    if current_ver < 14.0:
        text = text[:platform_match.start()] + "platform :ios, '14.0'" + text[platform_match.end():]
else:
    text = "platform :ios, '14.0'\n" + text

# 2. Idempotently inject pod 'MobileVLCKit', '~> <ver>' inside target 'App' do
pod_line = f"  pod 'MobileVLCKit', '~> {vlckit_ver}'"
if re.search(r"pod\s+['\"]MobileVLCKit['\"]", text):
    text = re.sub(r"^\s*pod\s+['\"]MobileVLCKit['\"].*$", pod_line, text, flags=re.MULTILINE)
else:
    target_match = re.search(r"^(target\s+['\"]App['\"]\s+do[^\n]*\n)", text, flags=re.MULTILINE)
    if target_match:
        insert_pos = target_match.end()
        # Prefer inserting right after capacitor_pods if present inside target block
        cap_pods_match = re.search(r"^([ \t]*capacitor_pods[^\n]*\n)", text[insert_pos:], flags=re.MULTILINE)
        if cap_pods_match:
            insert_pos += cap_pods_match.end()
        text = text[:insert_pos] + pod_line + "\n" + text[insert_pos:]
    else:
        text += f"\ntarget 'App' do\n{pod_line}\nend\n"

# 3. Idempotently ensure ENABLE_BITCODE=NO, ENABLE_USER_SCRIPT_SANDBOXING=NO, and deployment target >= 14.0
marker = "# CloudAutoStrm VLCKit Xcode 15/16 build settings"
post_snippet = f"""  {marker}
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      config.build_settings['ENABLE_BITCODE'] = 'NO'
      config.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
      if config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < 14.0
        config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '14.0'
      end
    end
  end
"""

if marker not in text:
    post_match = re.search(r"^post_install\s+do\s+\|installer\|[^\n]*\n", text, flags=re.MULTILINE)
    if post_match:
        # Insert right before the closing `end` of the post_install block
        tail = text[post_match.end():]
        end_match = re.search(r"^end\b", tail, flags=re.MULTILINE)
        if end_match:
            insert_at = post_match.end() + end_match.start()
            text = text[:insert_at] + post_snippet + text[insert_at:]
        else:
            text += "\n" + post_snippet
    else:
        text += f"\npost_install do |installer|\n{post_snippet}end\n"

podfile_path.write_text(text, encoding="utf-8", newline="\n")
print(f"Updated Podfile with MobileVLCKit ~> {vlckit_ver}")
PYEOF

echo "==> Registering all 5 plugin/player files and build settings in ${IOS_PROJ}"
ruby - "${IOS_PROJ}" <<'RBEOF'
require 'xcodeproj'

project_path = ARGV[0]
project = Xcodeproj::Project.open(project_path)
target = project.targets.find { |t| t.name == 'App' } || project.targets.first
app_group = project.main_group.find_subpath('App', true)

files = %w[
  ExternalPlayerPlugin.swift
  ExternalPlayerPlugin.m
  NativePlayerPlugin.swift
  NativePlayerPlugin.m
  VLCPlayerViewController.swift
]

files.each do |filename|
  existing_ref = app_group.files.find { |f| File.basename(f.path.to_s) == filename }
  file_ref = existing_ref || app_group.new_file(filename)
  already_in_build = target.source_build_phase.files_references.any? do |ref|
    File.basename(ref.path.to_s) == filename
  end
  target.source_build_phase.add_file_reference(file_ref) unless already_in_build
end

target.build_configurations.each do |config|
  config.build_settings['ENABLE_BITCODE'] = 'NO'
  config.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
  if config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < 14.0
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '14.0'
  end
end

project.save
puts "Registered #{files.join(', ')} and updated build settings in #{target.name}"
RBEOF

if command -v pod >/dev/null 2>&1; then
  echo "==> Running CocoaPods install in ${IOS_DIR}"
  (cd "${IOS_DIR}" && LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 pod install)
else
  echo "Warning: CocoaPods ('pod') not found in PATH. Run 'cd ios/App && pod install' before building." >&2
fi

echo "==> iOS MobileVLCKit overlay applied successfully."
