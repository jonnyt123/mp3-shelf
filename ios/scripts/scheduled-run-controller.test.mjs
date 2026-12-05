import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {runInNewContext} from 'node:vm';
const controller=runInNewContext(readFileSync(new URL('./scheduled-run-controller.js',import.meta.url),'utf8'),{Date,Map,Set,Promise,JSON,Object,Error});
const p='a'.repeat(40), i='b'.repeat(40), m='c'.repeat(40), q='d'.repeat(40), delivered='e'.repeat(40);
const source='ios/MP3Shelf/Services/LyricsParser.swift', slot='202611292148', path='ios/automation/requests/product-run-'+slot+'.json';
function fixture({existing=false,production=false,active=false,failed=false,stale=false,ambiguous=false,recovery=false,privateRepo=false,lostReply=false,guardLayout=null}={}) {
  let written=null, writes=0;
  const payload={kind:'edit',lane:'product',parent:stale?m:p,message:'Fix lyric fixture',edits:[{path:source,before:'old',after:'new'}]};
  const body={...payload,origin:{kind:'scheduled',slot,runId:'fixture'}};
  const workflow={id:9,name:'MP3 Shelf draft delivery',head_sha:q,status:active?'in_progress':'completed',conclusion:failed?'failure':'success',html_url:'https://github.com/jonnyt123/mp3-shelf/actions/runs/9'};
  const repo='https://api.github.com/repos/jonnyt123/mp3-shelf';
  const wrap=content=>({result:{content:JSON.stringify(content)}});
  const hasRequest=()=>existing||written!==null;
  const tools={
    async mcp__Automations__peek(){return {automations:[]};},
    async mcp__GitHub__fetch({url}){
      const r=url.slice(repo.length);
      if(r==='')return wrap({private:privateRepo});
      if(r.startsWith('/git/ref/heads/'))return wrap({object:{sha:r.endsWith('/main')?m:r.endsWith('/agent/mp3-native-product')?p:i}});
      if(r.startsWith('/git/trees/')){
        if(guardLayout && r.startsWith('/git/trees/'+m)){
          const prefix=guardLayout.mainWorkflow?'.github/workflows':'ios/ci';
          return wrap({tree:[{path:prefix+'/ios-build.yml',type:'blob',mode:'100644'}],truncated:false});
        }
        if(guardLayout && r.startsWith('/git/trees/'+i)){
          return wrap({tree:[
            {path:'.github/workflows/ios-build.yml',sha:'bff30bf374e25d84eaea7ef188832ff09fef0f89'},
            {path:'.github/workflows/mp3-shelf-delivery.yml',sha:guardLayout.inboxDrift?q:'3f0edeb9da8e2df6f421bf18f06b358abb9ef366'},
          ],truncated:false});
        }
        return wrap({tree:r.includes(p)?[{path:source,type:'blob',mode:'100644'}]:recovery?[{path:'ios/automation/recovery/product.json',type:'blob'}]:[],truncated:false});
      }
      if(r.startsWith('/commits?')&&r.includes('&path='))return wrap(hasRequest()?[{sha:q}]:[]);
      if(r==='/commits/'+q)return wrap({parents:[{sha:i}],files:[{filename:written?.path||path,status:'added'}]});
      if(r==='/commits/'+delivered)return wrap({parents:[{sha:p}],files:[{filename:source}],commit:{message:'MP3-Shelf-Request: '+q}});
      if(r.startsWith('/commits?sha='))return wrap(production?[{sha:delivered,commit:{message:'MP3-Shelf-Request: '+q}}]:[]);
      if(r.startsWith('/actions/runs?'))return wrap({workflow_runs:existing||active?[workflow]:[]});
      if(r==='/actions/runs/9/jobs')return wrap({jobs:[{name:'verify',conclusion:'success'},{name:'publish',conclusion:'success'}]});
      if(r.startsWith('/pulls?'))return wrap([]);
      throw Error('Unexpected fixture route '+r);
    },
    async mcp__GitHub__fetch_file({path}){return {result:{content:path===source?(ambiguous?'old old':'old'):path.includes('/recovery/')?JSON.stringify({...payload,id:'fixture'}):written?.content||JSON.stringify(body)}};},
    async mcp__GitHub__create_file(args){writes++;written=args;if(lostReply)throw Error('Lost reply');return {result:{commit_sha:q}};}
  };
  return {tools,payload,writes:()=>writes};
}
test('missing completed request is not a delivery',async()=>{const f=fixture();assert.equal((await controller(f.tools,'product',{mode:'inspect',slot})).state,'NO_REQUEST_FOUND');assert.equal(f.writes(),0);});
test('no prepared work requires a new author',async()=>{const f=fixture();assert.equal((await controller(f.tools,'product',{mode:'start',slot})).state,'NEEDS_AUTHOR');});
test('submit verifies request bytes, never credits queued work',async()=>{const f=fixture();const r=await controller(f.tools,'product',{mode:'submit',slot,payload:f.payload});assert.equal(r.state,'QUEUED');assert.equal(r.request,q);assert.equal(f.writes(),1);assert.equal((await controller(f.tools,'product',{mode:'submit',slot,payload:f.payload})).state,'QUEUED');assert.equal(f.writes(),1);});
test('successful workflow and exact trailer establish publication but not runtime evidence',async()=>{const f=fixture({existing:true,production:true});const r=await controller(f.tools,'product',{mode:'inspect',slot});assert.equal(r.state,'VERIFIED_DELIVERY');assert.equal(r.production,delivered);assert.equal(r.runtime,'UNVERIFIED');});
test('failed workflow remains failed without replay',async()=>{const f=fixture({existing:true,failed:true});assert.equal((await controller(f.tools,'product',{mode:'start',slot})).state,'FAILED_VERIFY_OR_PUBLISH');assert.equal(f.writes(),0);});
test('stale or ambiguous edits fail before writes',async()=>{for(const flags of [{stale:true},{ambiguous:true}]){const f=fixture(flags);await assert.rejects(controller(f.tools,'product',{mode:'submit',slot,payload:f.payload}),/Stale|ambiguous/);assert.equal(f.writes(),0);}});
test('prepared work is recovered once with manual provenance',async()=>{const f=fixture({recovery:true});const r=await controller(f.tools,'product',{mode:'recover',slot,manualRecovery:true});assert.equal(r.state,'QUEUED');assert.equal(r.origin,'manual-recovery');assert.match(r.path,/product-recovery-fixture\.json$/);assert.equal(f.writes(),1);});
test('active delivery blocks new work',async()=>{const f=fixture({active:true});assert.equal((await controller(f.tools,'product',{mode:'submit',slot,payload:f.payload})).state,'WAIT_ACTIVE_DELIVERY');assert.equal(f.writes(),0);});
test('private repository blocks hosted CI',async()=>{const f=fixture({privateRepo:true});await assert.rejects(controller(f.tools,'product',{mode:'submit',slot,payload:f.payload}),/Public CI/);assert.equal(f.writes(),0);});
test('lost write reply is resolved by exact readback',async()=>{const f=fixture({lostReply:true});assert.equal((await controller(f.tools,'product',{mode:'submit',slot,payload:f.payload})).state,'QUEUED');assert.equal(f.writes(),1);});

test('bounded gate distinguishes absent work from existing request',async()=>{const f=fixture();const g=await controller(f.tools,'product',{mode:'gate',slot});assert.equal(g.state,'NEEDS_AUTHOR');assert.equal(g.head,p);assert.equal(g.path,path);assert.equal((await controller(f.tools,'product',{mode:'gate',slot,inspectOnly:true})).state,'NO_REQUEST_FOUND');const existing=fixture({existing:true});assert.equal((await controller(existing.tools,'product',{mode:'gate',slot})).state,'RECONCILE');});
test('bounded recovery returns immutable work order without writing',async()=>{const f=fixture({recovery:true});const g=await controller(f.tools,'product',{mode:'gate',slot});assert.equal(g.state,'RECOVERY_READY');assert.equal(g.payload.parent,p);assert.match(g.path,/product-recovery-fixture\.json$/);assert.equal(f.writes(),0);});
test('bounded validation rejects invalid ownership and ambiguous anchors',async()=>{const f=fixture();const ticket=await controller(f.tools,'product',{mode:'gate',slot});const good=await controller(f.tools,'product',{mode:'validate',ticket,payload:f.payload});assert.equal(good.state,'VALIDATED');await assert.rejects(controller(f.tools,'product',{mode:'validate',ticket,payload:{...f.payload,edits:[{path:'ios/MP3Shelf/Services/MusicLibrary.swift',before:'old',after:'new'}]}}),/ownership/);const bad=fixture({ambiguous:true});await assert.rejects(controller(bad.tools,'product',{mode:'validate',ticket,payload:bad.payload}),/ambiguous/);});
test('bounded write refuses unguarded tickets',async()=>{const f=fixture();const ticket=await controller(f.tools,'product',{mode:'gate',slot});const validated=await controller(f.tools,'product',{mode:'validate',ticket,payload:f.payload});await assert.rejects(controller(f.tools,'product',{mode:'write',ticket:validated}),/Guard receipt/);assert.equal(f.writes(),0);});


test('bounded guard accepts inactive workflow references on the default branch',async()=>{
  const f=fixture({guardLayout:{}});
  const ticket=await controller(f.tools,'product',{mode:'gate',slot});
  const validated=await controller(f.tools,'product',{mode:'validate',ticket,payload:f.payload});
  const guarded=await controller(f.tools,'product',{mode:'guard',ticket:validated});
  assert.equal(guarded.state,'GUARDED');
  assert.equal(guarded.main,m);
  assert.equal(f.writes(),0);
});

test('bounded guard still refuses an active default workflow or modified inbox workflow',async()=>{
  for(const [guardLayout,expected] of [
    [{mainWorkflow:true},/Default-branch workflow policy changed/],
    [{inboxDrift:true},/Workflow policy changed/],
  ]){
    const f=fixture({guardLayout});
    const ticket=await controller(f.tools,'product',{mode:'gate',slot});
    const validated=await controller(f.tools,'product',{mode:'validate',ticket,payload:f.payload});
    await assert.rejects(controller(f.tools,'product',{mode:'guard',ticket:validated}),expected);
    assert.equal(f.writes(),0);
  }
});
