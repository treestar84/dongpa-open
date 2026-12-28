#!/usr/bin/env python3
"""Force-stop only the isolated QA package; never open a broker connection."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import time

PACKAGE = 'com.dongpa.open.offlineqa'
ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True)
    parser.add_argument('--ui', action='store_true', help='Run foreground UI test after verifying the isolated APK identity')
    args = parser.parse_args()
    adb = ['adb', '-s', args.device]

    def call(*parts, check=True):
        result = subprocess.run([*adb, *parts], text=True, capture_output=True,
                                check=False, timeout=60)
        if check and result.returncode:
            raise RuntimeError(f'ADB {parts[0]} failed: {result.stdout.strip()} {result.stderr.strip()}')
        return result.stdout.strip()

    if (not args.device.startswith('emulator-') or
            call('shell', 'cmd', 'connectivity', 'airplane-mode') != 'enabled' or
            'Wifi is disabled' not in call('shell', 'cmd', 'wifi', 'status')):
        parser.error('Use a disposable emulator with airplane mode on and Wi-Fi off.')
    abi = call('shell', 'getprop', 'ro.product.cpu.abi')
    platform = {'arm64-v8a': 'android-arm64', 'x86_64': 'android-x64'}.get(abi)
    if platform is None:
        parser.error('Use an arm64-v8a or x86_64 emulator.')
    env = dict(os.environ, ORG_GRADLE_PROJECT_offlineQa='true')
    target = 'integration_test/offline_operation_test.dart' if args.ui else 'integration_test/offline_recovery_app.dart'
    subprocess.run(['flutter', 'build', 'apk', '--debug', '--no-pub', '--target-platform',
                    platform, '--target', target],
                   cwd=ROOT, env=env, check=True)
    apk = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
    sdk = Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME')
               or Path.home() / 'Library/Android/sdk')
    aapts = sorted((sdk / 'build-tools').glob('*/aapt'))
    if not aapts:
        raise RuntimeError('Cannot verify isolated APK package: aapt unavailable')
    metadata = subprocess.check_output([str(aapts[-1]), 'dump', 'badging', str(apk)], text=True)
    if not re.search(r"^package: name='" + re.escape(PACKAGE) + "'", metadata, re.M):
        raise RuntimeError('Refusing to install a non-QA APK')
    if args.ui:
        policy = call('shell', 'dumpsys', 'window', 'policy')
        if 'showing=true' in policy or 'interactiveState=INTERACTIVE_STATE_AWAKE' not in policy:
            raise RuntimeError('Unlock the device and keep the QA app in the foreground')
        subprocess.run(['flutter', 'test', '--no-uninstall', '--no-pub', target, '-d', args.device], cwd=ROOT, env=env, check=True)
        return
    report = {'passed': False, 'phases': [],
              'entryPoint': 'integration_test/offline_recovery_app.dart'}
    output = ROOT / 'build/offline-recovery-report.json'
    try:
        call('install', '-t', '-r', str(apk))
        call('shell', 'pm', 'clear', PACKAGE)
        for expected in ['intent_committed', 'transaction_open', 'passed']:
            call('shell', 'am', 'start', '-n', PACKAGE + '/com.dongpa.trade_bot.MainActivity')
            deadline = time.monotonic() + 45
            while True:
                raw = call('shell', 'run-as', PACKAGE, 'cat', 'files/offline-recovery.json', check=False)
                try:
                    state = json.loads(raw)
                except json.JSONDecodeError:
                    state = {}
                if state.get('phase') == 'failed':
                    raise RuntimeError(state)
                if state.get('phase') == expected:
                    report['phases'].append(state)
                    print(json.dumps(state), flush=True)
                    if state.get('httpClientAttempts') != 0:
                        raise RuntimeError('HTTP block evidence missing or network attempted')
                    break
                if time.monotonic() >= deadline:
                    raise RuntimeError(f'Timed out waiting for {expected}; last={state}')
                time.sleep(0.5)
            if expected != 'passed':
                call('shell', 'am', 'force-stop', PACKAGE)
                if call('shell', 'pidof', PACKAGE, check=False):
                    raise RuntimeError('Process survived force-stop')
        phases = report['phases']
        if [phase.get('rehearsal') for phase in phases] != ['accepted', 'resumed_once', 'paused']:
            raise RuntimeError('The virtual clock did not recover in the expected order')
        receipts = phases[0].get('rehearsalReceipts', 0)
        if receipts < 1 or any(phase.get('rehearsalReceipts') != receipts or
                               phase.get('rehearsalDays') != 1 for phase in phases[1:]):
            raise RuntimeError('The synthetic receipt or settled day count changed on restart')
        report['httpClientAttempts'] = sum(
            phase['httpClientAttempts'] for phase in report['phases'])
        report['passed'] = True
    finally:
        output.write_text(json.dumps(report, indent=2) + '\n')
        call('uninstall', PACKAGE, check=False)
        print(f'Report: {output}', flush=True)


if __name__ == '__main__':
    main()
