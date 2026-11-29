import {test} from 'node:test';
import assert from 'node:assert/strict';
import {checkCandidate} from './check-delivery-candidate.mjs';
const playlist = 'ios/MP3Shelf/Services/PlaylistCSV.swift';
const music = 'ios/MP3Shelf/Models/MusicModels.swift';
const playlistTest = 'ios/Tests/PlaylistCSVTests.swift';
const player = 'ios/MP3Shelf/Views/PlayerViews.swift';
const spotify = 'ios/MP3Shelf/Services/SpotifyService.swift';
function fixture(files, overrides = {}) {
  const calls = [], logs = [];
  const args = {files,temp:'/tmp',exists:()=>true,run:(command,args)=>calls.push([command,...args]),log:line=>logs.push(line),...overrides};
  checkCandidate(args);
  return {calls,logs};
}
test('playlist source or test change compiles and executes the actual three-file suite',()=>{
  for (const changed of [playlist,playlistTest]) {
    const {calls,logs} = fixture([changed]);
    assert.deepEqual(calls[2],['swiftc',music,playlist,playlistTest,'-o','/tmp/mp3-PlaylistCSVTests']);
    assert.deepEqual(calls[3],['/tmp/mp3-PlaylistCSVTests']);
    assert(logs.includes('EXECUTED_SWIFT_REGRESSION: '+playlistTest));
  }
});
test('compiler or runtime failure propagates and cannot report executed regression',()=>{
  for (const failAt of ['swiftc','/tmp/mp3-PlaylistCSVTests']) {
    const logs=[];
    assert.throws(()=>fixture([playlist],{log:line=>logs.push(line),run:(cmd,args)=>{
      if(cmd===failAt && (cmd!=='swiftc'||args.includes('-o'))) throw Error('failed');
    }}),/failed/);
    assert(!logs.some(line=>line.startsWith('EXECUTED_SWIFT_REGRESSION')));
  }
});
test('missing affected test is an error',()=>{
  assert.throws(()=>fixture([playlist],{exists:p=>p!==playlistTest}),/Missing affected Swift suite input/);
});
test('shared model changes execute all dependent portable suites',()=>{
  const {logs}=fixture([music]);
  for(const name of ['PlaylistCSVTests','PlaybackInterruptionTests','SourceDiscoveryJobTests']) assert(logs.includes('EXECUTED_SWIFT_REGRESSION: ios/Tests/'+name+'.swift'));
});
test('Apple-only view changes explicitly report syntax-only',()=>{
  const {calls,logs}=fixture([player]);
  assert.equal(calls.length,2);
  assert(logs.includes('SYNTAX_ONLY_NATIVE_UNVERIFIED: '+player));
});
test('Spotify service changes run the standalone regression without claiming full compilation',()=>{
  const {calls,logs}=fixture([spotify]);
  assert(calls.some(c=>c[0]==='swift'&&c[1]==='ios/Tests/SpotifyRefreshTests.swift'));
  assert(logs.includes('SYNTAX_ONLY_NATIVE_UNVERIFIED: '+spotify));
});
test('out-of-scope candidate paths fail closed',()=>{
  assert.throws(()=>fixture(['../../secret.swift']),/Unexpected candidate paths/);
});
