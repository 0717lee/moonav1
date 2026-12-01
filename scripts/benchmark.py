#!/usr/bin/env python3
"""Build and measure the public API benchmark sequentially on three backends.

--compare-with alternates fresh runs of preserved baseline/current artifacts.
Builds, process startup, fixture preparation and pixel checks are not timed.
Timed sections include the benchmark closure and bench.keep anti-optimization overhead.
No dependencies are downloaded and no result is uploaded.
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import shutil
import statistics
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TARGETS = ('native', 'js', 'wasm-gc')
SUITES = {
    'api': ('benchmarks', 'scripts/generate-benchmark-fixtures.py', 10,
            'tests/fixtures/rgba16/manifest.json'),
    'large': ('benchmarks/large', 'scripts/generate-large-reference.py', 5,
              'tests/fixtures/av1-large-images/manifest.json'),
    'stream': ('benchmarks/stream', 'scripts/generate-stream-reference.py', 5,
               'tests/fixtures/av1-stream/manifest.json'),
}


def run(command):
    result = subprocess.run(command, cwd=ROOT, capture_output=True,
                            text=True, encoding='utf-8')
    if result.returncode:
        sys.stderr.write(result.stdout + result.stderr)
        raise SystemExit(f'Command failed ({result.returncode}): {subprocess.list2cmdline(command)}')
    return result


def digest(paths):
    value = hashlib.sha256()
    for path in sorted(paths):
        value.update(path.relative_to(ROOT).as_posix().encode())
        value.update(b'\0')
        value.update(path.read_bytes())
        value.update(b'\0')
    return value.hexdigest()


def sha256(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        while chunk := stream.read(4 * 1024 * 1024):
            value.update(chunk)
    return value.hexdigest()


def local_path(value):
    text = str(value)
    if text.lower().startswith('\\\\?\\unc\\'):
        text = '\\\\' + text[8:]
    elif text.startswith('\\\\?\\'):
        text = text[4:]
    return Path(text)


def command(target, path, args=()):
    if target == 'js':
        return ['node', str(path), *args]
    if target == 'wasm-gc':
        return ['moonrun', str(path), *(['--', *args] if args else [])]
    return [str(path), *args]


def git_command(*args):
    executable = shutil.which('git')
    if executable is None:
        candidate = Path(os.environ.get('ProgramFiles', r'C:\Program Files')) / 'Git/cmd/git.exe'
        if candidate.is_file():
            executable = str(candidate)
    if executable is None:
        raise SystemExit('git executable not found')
    return [executable, *args]


def fixture_info(suite, package, selected):
    manifest_path = ROOT / SUITES[suite][3]
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    cases = {case['name']: case for case in manifest['cases']}
    if suite == 'api':
        source = (ROOT / package / 'fixtures.mbt').read_text(encoding='utf-8')
        names = re.findall(r'name:\s*"([^"]+)"', source)
    else:
        names = selected or list(cases)
    records = []
    for name in names:
        case = cases[name]
        frames = case.get('frames', [])
        record = {
            'name': name,
            'width': case['width'],
            'height': case['height'],
            'frames': len(frames) if isinstance(frames, list) else frames,
        }
        if 'depth' in case:
            record['depth'] = case['depth']
        if 'source' in case:
            record['source'] = case['source']
        records.append(record)
    return {
        'manifest': manifest_path.relative_to(ROOT).as_posix(),
        'embedded_file': (Path(package) / 'fixtures.mbt').as_posix(),
        'cases': records,
    }


def operation_info(name):
    operation = name.split('/', 1)[1] if '/' in name else name
    return {
        'operation': operation,
        'includes_decode': operation.startswith(('decode_', 'present_')),
        'includes_conversion': not operation.endswith('_native'),
        'includes_io': False,
    }


def nearest_rank(values, percentile):
    ordered = sorted(values)
    return ordered[max(0, math.ceil(percentile * len(ordered)) - 1)]


def aggregate_runs(report, variant='current'):
    rows = []
    indices = {}
    for run in report['runs']:
        if run['variant'] != variant:
            continue
        for summary in run['summaries']:
            key = (run['target'], summary['name'])
            if key not in indices:
                indices[key] = len(rows)
                rows.append({
                    'target': run['target'],
                    'name': summary['name'],
                    'samples_us': [],
                    **operation_info(summary['name']),
                })
            rows[indices[key]]['samples_us'].append(summary['median'])
    for row in rows:
        samples = row['samples_us']
        row['sample_count'] = len(samples)
        row['median_us'] = statistics.median(samples)
        row['p95_us'] = nearest_rank(samples, 0.95)
    return rows


def validate_summaries(result, batches):
    if not isinstance(result, list) or not result:
        raise SystemExit('Invalid benchmark summaries: expected a non-empty array')
    names = set()
    for summary in result:
        name = summary.get('name') if isinstance(summary, dict) else None
        if not isinstance(name, str) or not name.strip() or name in names:
            raise SystemExit('Invalid or duplicate benchmark summary')
        names.add(name)
        if summary.get('median', 0) <= 0 or summary.get('runs') != batches or summary.get('batch_size', 0) <= 0:
            raise SystemExit(f'Invalid benchmark summary: {name}')


def write_report(path, report):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--label', required=True)
    parser.add_argument('--target-dir', default='_build/benchmark')
    parser.add_argument('--targets', nargs='+', choices=TARGETS, default=list(TARGETS))
    parser.add_argument('--repetitions', '--samples', dest='repetitions', type=int, default=3,
                        help='process samples per target and benchmark operation')
    parser.add_argument('--machine', default=platform.processor())
    parser.add_argument('--compare-with', type=Path)
    parser.add_argument('--suite', choices=SUITES, default='api')
    parser.add_argument('--case', action='append', default=[], help='select a named large/stream fixture (repeatable)')
    parser.add_argument('--build-only', action='store_true', help='save artifacts/identity without timing')
    parser.add_argument('--verify-only', action='store_true', help='run embedded correctness checks without timing')
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error('--repetitions must be positive')
    if args.build_only and args.verify_only:
        parser.error('--build-only and --verify-only are mutually exclusive')
    if args.case and args.suite not in ('large', 'stream'):
        parser.error('--case is available for the large and stream suites')
    package, generator, batches, _ = SUITES[args.suite]
    if args.case:
        corpus = 'av1-large-images' if args.suite == 'large' else 'av1-stream'
        known = {c['name'] for c in json.loads((ROOT / f'tests/fixtures/{corpus}/manifest.json').read_text(encoding='utf-8'))['cases']}
        if set(args.case) - known:
            parser.error('Unknown fixture name')
    run([sys.executable, generator, '--check'])
    fixtures = fixture_info(args.suite, package, args.case)
    harness_files = [p for p in (ROOT / package).glob('*.mbt')
                     if not p.stem.endswith(('_test', '_wbtest'))]
    harness = digest(harness_files + [ROOT / package / 'moon.pkg'])
    sources = [p for p in ROOT.glob('*.mbt') if not p.stem.endswith(('_test', '_wbtest'))]
    report = {
        'label': args.label,
        'suite': args.suite,
        'cases': args.case,
        'fixtures': fixtures,
        'targets': args.targets,
        'repetitions': args.repetitions,
        'verify_only': args.verify_only,
        'created_utc': datetime.now(timezone.utc).isoformat(),
        'machine': args.machine,
        'platform': platform.platform(),
        'python_version': platform.python_version(),
        'moon_version': run(['moon', 'version', '--all']).stdout.strip(),
        'node_version': run(['node', '--version']).stdout.strip() if 'js' in args.targets else None,
        'git_head': run(git_command('rev-parse', 'HEAD')).stdout.strip(),
        'source_sha256': digest(sources + [ROOT / 'moon.mod', ROOT / 'moon.pkg']),
        'harness_sha256': harness,
        'unit': 'microseconds per operation',
        'sampling': {
            'warmup': 'adaptive doubling until a trial exceeds 100 ms',
            'warmup_threshold_ms': 100,
            'batches_per_process': batches,
            'winsorization_pct': 5,
            'process_samples': args.repetitions,
            'p95_method': 'nearest-rank over per-process median values',
        },
        'timing': {
            'boundary': 'benchmark closure including bench.keep anti-optimization overhead',
            'fixture_storage': 'embedded in the executable',
            'includes_io': False,
            'includes_process_startup': False,
            'includes_fixture_preparation': False,
            'includes_correctness_checks': False,
            'conversion_is_per_operation': True,
        },
        'artifacts': {},
        'runs': [],
        'verification': [],
        'aggregates': [],
    }
    baseline = None
    if args.compare_with:
        baseline = json.loads(args.compare_with.read_text(encoding='utf-8'))
        if baseline['harness_sha256'] != harness:
            parser.error('Baseline used a different benchmark harness')
        report['baseline'] = {k: baseline[k] for k in (
            'label', 'source_sha256', 'harness_sha256', 'moon_version', 'artifacts')}
    log_dir = ROOT / args.target_dir
    log_dir.mkdir(parents=True, exist_ok=True)
    # Build first, then measure one process at a time. Parsing artifacts_path
    # keeps the runner independent of Moon's backend output directory layout.
    for target in args.targets:
        print(f'Building {target} (release)...', flush=True)
        built = run(['moon', 'run', package, '--frozen', '--release', '--target', target,
                     '--target-dir', args.target_dir, '--build-only', '--output-json'])
        (log_dir / f'build-{target}.log').write_text(
            built.stdout + built.stderr, encoding='utf-8')
        artifacts = [json.loads(line)['artifacts_path'] for line in built.stdout.splitlines()
                     if line.startswith('{') and '"artifacts_path"' in line]
        if len(artifacts) != 1 or len(artifacts[0]) != 1:
            raise SystemExit(f'Unexpected Moon artifact output for {target}')
        path = local_path(artifacts[0][0]).resolve()
        report['artifacts'][target] = {
            'path': path.relative_to(ROOT).as_posix(), 'sha256': sha256(path)}
        if baseline:
            old = baseline['artifacts'][target]
            if sha256(ROOT / old['path']) != old['sha256']:
                raise SystemExit(f'Baseline artifact changed: {old["path"]}')
        write_report(args.output, report)
    if args.build_only:
        print(f'Saved build identity: {args.output}')
        return
    if args.verify_only:
        for target in args.targets:
            print(f'Verifying {target}...', flush=True)
            path = ROOT / report['artifacts'][target]['path']
            result = run(command(target, path, ['--verify-only', *args.case]))
            report['verification'].append({
                'target': target,
                'status': 'passed',
                'output': result.stdout + result.stderr,
            })
            write_report(args.output, report)
        print(f'Saved verification report: {args.output}')
        return
    for target in args.targets:
        for repetition in range(args.repetitions):
            variants = [('current', report)]
            if baseline:
                variants.append(('baseline', baseline))
                if repetition % 2 == 0:
                    variants.reverse()
            for variant, source in variants:
                print(f'Measuring {target} {variant} {repetition + 1}/{args.repetitions}...', flush=True)
                path = ROOT / source['artifacts'][target]['path']
                result = json.loads(run(command(target, path, args.case)).stdout)
                validate_summaries(result, batches)
                report['runs'].append({'target': target, 'variant': variant,
                                       'repetition': repetition + 1, 'summaries': result})
                write_report(args.output, report)
    report['aggregates'] = aggregate_runs(report)
    write_report(args.output, report)
    baseline_rows = aggregate_runs(report, 'baseline') if baseline else []
    previous = {(row['target'], row['name']): row['median_us'] for row in baseline_rows}
    for summary in report['aggregates']:
        value = summary['median_us']
        delta = ''
        before = previous.get((summary['target'], summary['name']))
        if before is not None:
            delta = f', {100 * (value / before - 1):+.1f}% vs baseline'
        print(f'{summary["target"]} {summary["name"]}: median {value:.3f} us, '
              f'p95 {summary["p95_us"]:.3f} us{delta}')
    print(f'Saved {args.output}')


if __name__ == '__main__':
    main()
