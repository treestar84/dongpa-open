#!/usr/bin/env python3
"""Run the synthetic workspace flow on an offline emulator and export its actual frames."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'com.dongpa.open.offlineqa'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--large-text', action='store_true',
                        help='Capture the flow on an emulator already set to large text')
    flow = parser.add_mutually_exclusive_group()
    flow.add_argument('--backtest', action='store_true',
                      help='Run the real simulator and cost comparison on synthetic prices')
    flow.add_argument('--ticket', action='store_true',
                      help='Compare an offline daytime plan during a simulated regular session')
    flow.add_argument('--market', action='store_true',
                      help='Capture chart inspection, macro sources and the heatmap')
    flow.add_argument('--guide', action='store_true',
                      help='Follow the beginner guide from Today to the daily routine')
    flow.add_argument('--holding-adjustment', action='store_true',
                        help='Review a manual sale, retry a failed balance read, and verify the saved plan')
    args = parser.parse_args()
    adb = ['adb', '-s', args.device]

    def read(*command):
        return subprocess.check_output([*adb, *command], text=True).strip()

    if not args.device.startswith('emulator-') or read('shell', 'cmd', 'connectivity', 'airplane-mode') != 'enabled' or 'Wifi is disabled' not in read('shell', 'cmd', 'wifi', 'status'):
        parser.error('Use an isolated emulator with airplane mode on and Wi-Fi off.')
    if args.large_text and float(read('shell', 'settings', 'get', 'system', 'font_scale')) < 1.5:
        parser.error('Large-text captures require system font_scale of at least 1.5.')
    args.output.mkdir(exist_ok=True, parents=True)
    env = dict(os.environ, ORG_GRADLE_PROJECT_offlineQa='true')
    if args.backtest:
        target = 'integration_test/backtest_lab_test.dart'
        expected = {'24-input', '25-result', '26-drawdown'}
    elif args.ticket:
        target = 'integration_test/ticket_review_test.dart'
        expected = {'22-review', '23-ticket', '27-actions', '28-confirm', '29-notice'}
    elif args.market:
        target = 'integration_test/market_reading_test.dart'
        expected = {'18-reading', '19-comparison', '20-pulse', '21-heatmap'}
    elif args.guide:
        target = 'integration_test/operating_guide_test.dart'
        expected = {'10-guide-start', '11-guide-contents', '12-guide-limits',
                    '13-guide-adjust', '14-guide-routine', '15-easy-today',
                    '16-easy-orders', '17-easy-balance', '30-balance'}
    elif args.holding_adjustment:
        target = 'integration_test/holding_adjustment_test.dart'
        expected = {'07-lot-review', '08-cash-review', '09-adjusted-plan'}
    else:
        target = 'integration_test/operating_workspace_test.dart'
        expected = {'01-home', '06-approval'}
        if not args.large_text:
            expected.update({'02-audit', '03-decision', '04-account', '05-settings'})
    command = ['flutter', 'test', '--no-uninstall', '--no-pub', '--reporter', 'expanded',
               '--dart-define=CAPTURE_OPERATING_UX=true', '-d', args.device,
               target]
    captured = set()
    with subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, env=env) as process:
        for line in process.stdout:
            print(line, end='', flush=True)
            marker = re.search(r'DONGPA_UX_FRAME ([0-9]{2}-[a-z]+(?:-[a-z]+)*)', line)
            if not marker:
                continue
            name = marker[1]
            if name not in expected:
                continue
            focused = read('shell', 'dumpsys', 'activity', 'activities')
            if not any(PACKAGE + '/' in row and 'ResumedActivity' in row for row in focused.splitlines()):
                raise RuntimeError('QA activity is not in the foreground')
            png = subprocess.check_output([*adb, 'exec-out', 'screencap', '-p'])
            if not png.startswith(bytes.fromhex('89504e470d0a1a0a')):
                raise RuntimeError('Missing PNG frame')
            filename = name + ('-large' if args.large_text else '') + '.png'
            (args.output / filename).write_bytes(png)
            captured.add(name)
        result = process.wait()
    if result == 0 and captured != expected:
        raise RuntimeError(f'Incomplete frame set: {sorted(captured)}')
    return result


if __name__ == '__main__':
    sys.exit(main())
