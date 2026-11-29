import {execFileSync} from 'node:child_process';
import {readFileSync, existsSync} from 'node:fs';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';

const models = 'ios/MP3Shelf/Models/';
const services = 'ios/MP3Shelf/Services/';
const tests = 'ios/Tests/';
const music = models + 'MusicModels.swift';
const archive = services + 'PortableShelfArchive.swift';
const suites = [
  [models + 'PlaybackOrder.swift', tests + 'PlaybackOrderTests.swift'],
  [services + 'LyricsParser.swift', tests + 'LyricsParserTests.swift'],
  [music, services + 'PlaylistCSV.swift', tests + 'PlaylistCSVTests.swift'],
  [music, tests + 'PlaybackInterruptionTests.swift'],
  [models + 'DownloadedAudioSignature.swift', tests + 'DownloadedAudioSignatureTests.swift'],
  [music, models + 'SourceDiscoveryJob.swift', tests + 'SourceDiscoveryJobTests.swift']
];

export function checkCandidate({files, temp, run, exists, log = console.log}) {
  if (!Array.isArray(files) || files.some(path => typeof path !== 'string' || !/^ios\/(MP3Shelf\/(Models|Services|Views)|Tests)\/[\w-]+\.swift$/.test(path))) {
    throw new Error('Unexpected candidate paths');
  }
  run('swiftc', ['--version']);
  for (const path of files) run('swiftc', ['-frontend', '-parse', path]);
  const covered = new Set();
  for (const suite of suites) {
    if (!suite.some(path => files.includes(path))) continue;
    // Standalone swiftc invocations must link the archive used by MusicModels.
    const sources = suite.includes(music) ? [archive, ...suite] : suite;
    // A missing affected suite must not silently downgrade to syntax checks.
    for (const path of sources) if (!exists(path)) throw new Error('Missing affected Swift suite input: ' + path);
    const test = suite.at(-1);
    const binary = join(temp, 'mp3-' + test.split('/').pop().replace('.swift', ''));
    run('swiftc', [...sources, '-o', binary]);
    run(binary, []);
    suite.forEach(path => covered.add(path));
    log('EXECUTED_SWIFT_REGRESSION: ' + test);
  }
  for (const test of [tests + 'SpotifyRefreshTests.swift', tests + 'SpotifyRetryAfterPolicyTests.swift']) {
    if (!files.includes(test) && !files.includes(services + 'SpotifyService.swift')) continue;
    if (!exists(test)) throw new Error('Missing affected Swift suite input: ' + test);
    run('swift', [test]);
    covered.add(test);
    // Source-bound standalone tests are not full SpotifyService compilation.
    log('EXECUTED_SWIFT_REGRESSION: ' + test);
  }
  for (const path of files) if (!covered.has(path)) log('SYNTAX_ONLY_NATIVE_UNVERIFIED: ' + path);
  log('Linux checks complete. Xcode, VoiceOver and physical-device acceptance require separate evidence.');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const temp = process.env.RUNNER_TEMP;
  if (!temp) throw new Error('RUNNER_TEMP required');
  const checkout = join(temp, 'mp3-candidate');
  const files = JSON.parse(readFileSync(join(temp, 'mp3-paths.json'), 'utf8'));
  const env = {PATH:process.env.PATH, HOME:process.env.HOME, TMPDIR:temp, LANG:'C.UTF-8'};
  function run(command,args) {
    console.log('+',command,...args);
    execFileSync(command,args,{cwd:checkout,env,stdio:'inherit',timeout:120000});
  }
  checkCandidate({files,temp,run,exists:path=>existsSync(join(checkout,path))});
}
