#!/usr/bin/env python3
"""把实际构建版本、来源提交和测试结果写入测试包的验收记录。"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--app', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
info = plistlib.loads((args.app / 'Contents/Info.plist').read_bytes())
log = Path('xcodebuild-test.log').read_text(errors='replace')
assert '** TEST SUCCEEDED **' in log, 'Tests did not succeed'
results = re.findall(r'Executed (\d+) tests?, with (\d+) failures', log)
assert results and int(results[-1][1]) == 0, results[-1:]
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(args.app)], check=True)
report = dict(version=info['CFBundleShortVersionString'], build=info['CFBundleVersion'],
              bundle_id=info['CFBundleIdentifier'], minimum_macos=info['LSMinimumSystemVersion'],
              source_head=os.environ['HEAD_SHA'],
              test_merge=subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
              ci_url=os.environ.get('CI_RUN_URL'), tests=int(results[-1][0]), failures=0,
              formal_release=False, physical_acceptance='Pending; CI is not physical or visual acceptance')
args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
print(f'Verified {report["version"]}, build {report["build"]}, {report["tests"]} tests.')
