// Execute this pinned expression in the connected worker, not in the publisher.
// The only write is a new JSON inbox request. GitHub's existing validator
// still owns candidate validation, tests and expected-head publication.
(async function scheduledRunController(tools, lane, options = {}) {
  const repo = 'jonnyt123/mp3-shelf', api = 'https://api.github.com/repos/' + repo;
  const inbox = 'agent/mp3-native-integration-delivery';
  const roles = {
    playback: ['agent/mp3-playback-delivery','Automation_97e3055466148191a5b7957e57b0577a',12,/^(PlaybackController|NativeAudioEngine|MusicLibrary|PortableShelfArchive|MusicModels|PlaybackOrder)$/, /^(Playback|PortableShelfArchive|MusicLibrary|NativeAudioEngine|MusicModels)/],
    downloads: ['agent/mp3-downloads-delivery','Automation_e003f5fea58c8191a0eb88d15a18670e',24,/^(SpotifyService|AudioSourceFinder|BackgroundAudioDownloader|DownloadPathProof|RecordingMatcher|SourceDiscoveryJob|DownloadedAudioSignature|DownloadManagerView|SpotifyViews)$/, /^(Spotify|Archive|AudioSource|Audius|Background|Download|Openverse|PCMConversion|RecordingMatcher|SourceDiscovery|WebAudio)/],
    ux: ['agent/mp3-ux-delivery','Automation_c0ff836ee8608191ab2b3c7a83bfc7f4',36,/^(LibraryViews|PlayerViews|MainView)$/, /^(LibraryViews|PlayerViews|MainView|Accessibility|QueueAccessibility)/],
    product: ['agent/mp3-native-product','Automation_9560c1b3e64c8191ba9cb5d7c037f957',48,/^(AppleMusicService|LyricsParser|PlaylistCSV|AppleMusicViews|LyricsView|ImportViews|OfflineReadinessService|OfflineReadinessView)$/, /^(AppleMusic|Lyrics|PlaylistCSV|ImportViews|OfflineReadiness)/],
    integration: [inbox,'Automation_11a0c1f3b3448191bb8fbf1f8fc198f7',0]
  };
  const check = (ok,msg) => { if (!ok) throw Error(msg); };
  const sha = /^[a-f0-9]{40}$/;
  check(Object.hasOwn(roles,lane), 'Unknown lane');
  const [branch, task, minute, sourceNames, testNames] = roles[lane];
  const mode = options.mode || 'start';
  check(['start','inspect','submit','recover','gate','validate','guard','write','receipt','proof'].includes(mode),'Unknown controller mode');
  const result = x => { check(x && !x.isError && x.result, 'Missing GitHub response'); return x.result; };
  const get = async path => JSON.parse(result(await tools.mcp__GitHub__fetch({url:api+path})).content);
  const file = async (path,ref) => result(await tools.mcp__GitHub__fetch_file({repository_full_name:repo,path,ref})).content;
  const headOf = async name => {
    const h=(await get('/git/ref/heads/'+name)).object?.sha;
    check(sha.test(h),'Invalid branch head: '+name); return h;
  };
  // Each connected phase performs at most six remote operations. The worker
  // carries the immutable ticket between calls; the existing inbox publisher
  // independently validates ownership, tested bytes and expected branch parent.
  const requestPrefix='ios/automation/requests/';
  function ticketCheck(t) {
    check(t?.lane===lane&&sha.test(t.head)&&sha.test(t.inboxHead)&&/^\d{12}$/.test(t.slot),'Invalid or cross-lane ticket');
    check(t.path===requestPrefix+lane+'-run-'+t.slot+'.json'||(typeof t.recoveryId==='string'&&/^[a-z0-9][a-z0-9-]{1,60}$/.test(t.recoveryId)&&t.path===requestPrefix+lane+'-recovery-'+t.recoveryId+'.json'),'Invalid request path');
    check(t.origin?.slot===t.slot&&['scheduled','unattributed','manual-recovery'].includes(t.origin.kind),'Invalid origin');
    return t;
  }
  const activeDeliveries=async()=>{
    const r=await get('/actions/runs?branch='+encodeURIComponent(inbox)+'&per_page=50');
    check(Array.isArray(r.workflow_runs),'Workflow history unavailable');
    return r.workflow_runs.some(w=>w.name==='MP3 Shelf draft delivery'&&w.status!=='completed');
  };
  function payloadCheck(t,p) {
    check(p?.lane===lane&&['edit','compose'].includes(p.kind)&&typeof p.message==='string'&&p.message.trim()&&p.message.length<=200&&!/[\r\n\0]/.test(p.message),'Invalid work order');
    if(p.kind==='edit') check(lane!=='integration'&&p.parent===t.head&&Array.isArray(p.edits)&&p.edits.length>0&&p.edits.length<=80,'Invalid or stale edit');
    else check(lane==='integration'&&Object.hasOwn(roles,p.sourceLane)&&p.sourceLane!=='integration'&&sha.test(p.source),'Invalid composition');
    return p;
  }
  function requestBody(t,p) {
    return {kind:p.kind,lane,parent:p.parent,message:p.message,...(p.kind==='edit'?{edits:p.edits}:{sourceLane:p.sourceLane,source:p.source}),origin:t.origin};
  }
  if(mode==='validate'){
    const t=ticketCheck(options.ticket),p=payloadCheck(t,options.payload||t.payload);
    if(p.kind==='compose'){
      const worker=await headOf(roles[p.sourceLane][0]);
      check(worker===p.source||(await get('/compare/'+p.source+'...'+worker)).status==='ahead','Composition source outside worker history');
    }else{
      const byPath=new Map();
      for(const e of p.edits){
        const prod=/^ios\/MP3Shelf\/(?:Models|Services|Views)\/([A-Za-z0-9_]+)\.swift$/.exec(e.path);
        const test=/^ios\/Tests\/([A-Za-z0-9_]+Tests)\.swift$/.exec(e.path);
        check((prod&&sourceNames.test(prod[1]))||(test&&testNames.test(test[1])),'Outside lane ownership: '+e.path);
        check(typeof e.after==='string'&&(typeof e.before==='string'||e.before===null)&&e.after!==e.before,'Invalid replacement');
        if(!byPath.has(e.path))byPath.set(e.path,[]);
        byPath.get(e.path).push(e);
      }
      check(byPath.size<=4&&[...byPath.keys()].some(p=>p.startsWith('ios/MP3Shelf/')),'Use one bounded production slice (at most four files)');
      const tree=await get('/git/trees/'+t.head+'?recursive=1');
      check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete lane tree');
      for(const [path,edits] of byPath){
        const e=tree.tree.find(e=>e.path===path);
        check(!e||e.mode==='100644','Unexpected file mode');
        let source=e?await file(path,t.head):'',original=source;
        for(const change of edits){
          if(change.before===null){check(!e&&edits.length===1&&change.after.length,'New file collision');source=change.after;continue;}
          const i=source.indexOf(change.before);
          check(change.before.length&&i>=0&&source.indexOf(change.before,i+1)<0,'Missing or ambiguous anchor: '+path);
          source=source.slice(0,i)+change.after+source.slice(i+change.before.length);
        }
        check(source!==original,'No source change: '+path);
      }
    }
    return {...t,payload:p,state:'VALIDATED',validatedBody:JSON.stringify(requestBody(t,p))};
  }
  if(mode==='guard'){
    const t=ticketCheck(options.ticket);
    check(t.state==='VALIDATED'&&t.validatedBody===JSON.stringify(requestBody(t,payloadCheck(t,t.payload))),'Validation receipt missing or changed');
    const [info,main,prs,tree,busy]=await Promise.all([get(''),headOf('main'),get('/pulls?state=open&per_page=100'),get('/git/trees/'+t.inboxHead+'?recursive=1'),activeDeliveries()]);
    check(info.private===false&&Array.isArray(prs)&&prs.length<100&&!prs.some(p=>[inbox,branch].includes(p.head?.ref)||[inbox,branch].includes(p.base?.ref)),'Public non-PR policy not established');
    if(busy)return {...t,state:'WAIT_ACTIVE_DELIVERY'};
    // These are the exact previously reviewed workflow blobs, not a heuristic
    // YAML parser. If workflows change, integration must review and update pins.
    const approved={'.github/workflows/ios-build.yml':'bff30bf374e25d84eaea7ef188832ff09fef0f89','.github/workflows/mp3-shelf-delivery.yml':'3f0edeb9da8e2df6f421bf18f06b358abb9ef366'};
    check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete workflow tree');
    const actual=tree.tree.filter(e=>/^\.github\/workflows\/[^/]+\.ya?ml$/.test(e.path));
    check(actual.length===Object.keys(approved).length&&actual.every(e=>e.sha===approved[e.path]),'Workflow policy changed; review exact blobs before submission');
    const mainTree=await get('/git/trees/'+main+'?recursive=1');
    check(Array.isArray(mainTree.tree)&&!mainTree.truncated&&!mainTree.tree.some(e=>/^\.github\/workflows\/[^/]+\.ya?ml$/.test(e.path)),'Default-branch workflow policy changed');
    return {...t,state:'GUARDED',main,guardedBody:t.validatedBody};
  }
  if(mode==='write'){
    const t=ticketCheck(options.ticket),p=payloadCheck(t,t.payload),body=requestBody(t,p);
    check(t.state==='GUARDED'&&t.validatedBody===JSON.stringify(body)&&t.guardedBody===t.validatedBody&&sha.test(t.main),'Guard receipt missing or changed');
    const [live,liveInbox,main,busy]=await Promise.all([headOf(branch),headOf(inbox),headOf('main'),activeDeliveries()]);
    check(live===t.head&&liveInbox===t.inboxHead&&main===t.main,'Ref changed after guard; refresh ticket and revalidate');
    if(busy)return {...t,state:'WAIT_ACTIVE_DELIVERY'};
    // Create-only path makes an interrupted or competing write recoverable.
    // On lost acknowledgement, the caller must run gate or receipt, not retry.
    const w=result(await tools.mcp__GitHub__create_file({repository_full_name:repo,branch:inbox,path:t.path,content:JSON.stringify(body,null,2)+'\n',message:'Request '+lane+': '+p.message}));
    check(sha.test(w.commit_sha),'Request acknowledgement missing; inspect path before retry');
    return {lane,slot:t.slot,head:t.head,state:'QUEUED',request:w.commit_sha,path:t.path,origin:t.origin.kind,runtime:'UNVERIFIED'};
  }
  if(mode==='receipt'){
    check(sha.test(options.request)&&typeof options.path==='string'&&options.path.startsWith(requestPrefix+lane+'-')&&/^ios\/automation\/requests\/[a-z0-9-]+\.json$/.test(options.path),'Invalid request identity');
    const [commit,raw,runs,head]=await Promise.all([get('/commits/'+options.request),file(options.path,options.request),get('/actions/runs?head_sha='+options.request),headOf(branch)]);
    check(commit.parents?.length===1&&commit.files?.length===1&&commit.files[0].filename===options.path&&commit.files[0].status==='added','Request creation proof missing');
    const p=JSON.parse(raw);
    check(p.lane===lane&&p.origin?.slot&&p.origin?.kind,'Request attribution missing');
    const workflow=runs.workflow_runs?.find(r=>r.name==='MP3 Shelf draft delivery'&&r.head_sha===options.request);
    const list=await get('/commits?sha='+encodeURIComponent(head)+'&per_page=50');
    check(Array.isArray(list),'Lane commit history unavailable');
    const published=list.find(c=>c.commit?.message?.split('\n').includes('MP3-Shelf-Request: '+options.request));
    const out={lane,slot:p.origin.slot,request:options.request,path:options.path,head,origin:p.origin.kind,runtime:'UNVERIFIED',workflow:workflow?.html_url||null};
    if(!published)return {...out,state:!workflow||workflow.status!=='completed'?'QUEUED':workflow.conclusion==='success'?'NO_PUBLICATION':'FAILED_VERIFY_OR_PUBLISH',conclusion:workflow?.conclusion};
    return {...out,state:'PUBLISHED_PENDING_PROOF',production:published.sha,payload:p,workflowId:workflow?.id,conclusion:workflow?.conclusion};
  }
  if(mode==='proof'){
    const t=options.ticket;
    check(t?.lane===lane&&t.state==='PUBLISHED_PENDING_PROOF'&&sha.test(t.production)&&sha.test(t.request),'Invalid publication receipt');
    const [c,live]=await Promise.all([get('/commits/'+t.production),headOf(branch)]);
    check(live===t.production||(await get('/compare/'+t.production+'...'+live)).status==='ahead','Publication not on live lane');
    const p=t.payload,paths=c.files?.map(f=>f.filename)||[];
    check(c.parents?.length===1&&c.commit?.message?.split('\n').includes('MP3-Shelf-Request: '+t.request)&&paths.some(x=>x.startsWith('ios/MP3Shelf/')&&x.endsWith('.swift')),'Missing production delta or exact trailer');
    if(p.kind==='edit')check(c.parents[0].sha===p.parent&&paths.every(x=>p.edits.some(e=>e.path===x)),'Unexpected publication parent or scope');
    else check(c.commit.message.split('\n').includes('Worker-Commit: '+p.source),'Missing composition trailer');
    const jobs=t.workflowId?(await get('/actions/runs/'+t.workflowId+'/jobs')).jobs:[];
    const verified=t.conclusion==='success'&&jobs?.some(j=>j.name==='verify'&&j.conclusion==='success')&&jobs?.some(j=>j.name==='publish'&&j.conclusion==='success');
    return {lane,slot:t.slot,state:verified?'VERIFIED_DELIVERY':'PUBLISHED_WORKFLOW_UNVERIFIED',request:t.request,production:t.production,paths,origin:t.origin,workflow:t.workflow,verifyJob:jobs?.find(j=>j.name==='verify')?.id||null,runtime:'UNVERIFIED'};
  }
  const idFor = time => new Date(time).toISOString().slice(0,16).replace(/[-:T]/g,'');
  let run=null;
  if (tools.mcp__Automations__peek) {
    try { run=(await tools.mcp__Automations__peek({jawbone_id:task})).automations?.find(a=>a.id===task)?.run_details?.last_run || null; } catch {}
  }
  const now = Date.now(), current = new Date(now);
  let scheduled=Date.UTC(current.getUTCFullYear(),current.getUTCMonth(),current.getUTCDate(),current.getUTCHours(),minute);
  if (scheduled-now>120000) scheduled-=3600000;
  const active = run?.recorded_status==='in_progress' && Number.isFinite(Date.parse(run.scheduled_for));
  if (active) scheduled=Date.parse(run.scheduled_for);
  const slot=options.slot || idFor(scheduled);
  check(/^\d{12}$/.test(slot),'Expected UTC YYYYMMDDHHMM slot');
  const prefix='ios/automation/requests/';
  const normalPath=prefix+lane+'-run-'+slot+'.json';
  const recoveryPath='ios/automation/recovery/'+lane+'.json';
  const [head,inboxHead] = await Promise.all([headOf(branch),headOf(inbox)]);
  const history=async path => get('/commits?sha='+encodeURIComponent(inboxHead)+'&path='+encodeURIComponent(path)+'&per_page=1');
  const workflowRuns=async () => {
    const r=await get('/actions/runs?branch='+encodeURIComponent(inbox)+'&per_page=50');
    check(Array.isArray(r.workflow_runs),'Workflow history unavailable');
    return r.workflow_runs;
  };
  async function evidence(path) {
    const commits=await history(path);
    check(Array.isArray(commits),'Request history unavailable');
    if (!commits.length) return null;
    const request=commits[0].sha;
    const commit=await get('/commits/'+request);
    check(sha.test(request) && commit.parents?.length===1 && commit.files?.length===1 && commit.files[0].filename===path && commit.files[0].status==='added','Request creation proof missing');
    const data=JSON.parse(await file(path,request));
    check(data.lane===lane && data.origin?.slot && data.origin?.kind,'Request attribution missing');
    if (data.origin.slot!==slot) return null;
    const runs=await workflowRuns();
    const workflow=runs.find(r=>r.head_sha===request && r.name==='MP3 Shelf draft delivery');
    const list=await get('/commits?sha='+encodeURIComponent(head)+'&per_page=50');
    check(Array.isArray(list),'Lane history unavailable');
    const published=list.find(c=>c.commit?.message?.split('\n').includes('MP3-Shelf-Request: '+request));
    const common={lane,slot,request,path,workflow:workflow?.html_url||null,origin:data.origin.kind,head};
    if (!published) {
      if (!workflow || workflow.status!=='completed') return {...common,state:'QUEUED',runtime:'UNVERIFIED'};
      return {...common,state:workflow.conclusion==='success'?'NO_PUBLICATION':'FAILED_VERIFY_OR_PUBLISH',runtime:'UNVERIFIED',conclusion:workflow.conclusion};
    }
    const remote=await get('/commits/'+published.sha);
    check(remote.parents?.length===1 && (data.kind!=='edit'||remote.parents[0].sha===data.parent),'Published parent mismatch');
    const paths=remote.files?.map(f=>f.filename)||[];
    check(paths.some(p=>p.startsWith('ios/MP3Shelf/')&&p.endsWith('.swift')),'No production source delta');
    if (data.kind==='edit') check(paths.every(p=>data.edits.some(e=>e.path===p)),'Unexpected production paths');
    if (data.kind==='compose') check(remote.commit.message.split('\n').includes('Worker-Commit: '+data.source),'Missing composition trailer');
    const jobs=workflow ? (await get('/actions/runs/'+workflow.id+'/jobs')).jobs : [];
    const verified=workflow?.conclusion==='success' && jobs?.some(j=>j.name==='verify'&&j.conclusion==='success') && jobs?.some(j=>j.name==='publish'&&j.conclusion==='success');
    return {...common,state:verified?'VERIFIED_DELIVERY':'PUBLISHED_WORKFLOW_UNVERIFIED',production:published.sha,paths,runtime:'UNVERIFIED',authorship:data.origin.kind==='scheduled'&&Boolean(data.origin.runId)?'scheduled-attributed':data.origin.kind};
  }
  if(mode==='gate'){
    const origin={kind:options.manualRecovery?'manual-recovery':active?'scheduled':'unattributed',slot,...(active&&run.id?{runId:run.id}:{})};
    const base={lane,slot,head,inboxHead,path:normalPath,origin,previousRun:run?.recorded_status||'UNKNOWN'};
    const commits=await history(normalPath);
    check(Array.isArray(commits),'Request history unavailable');
    if(commits.length)return {...base,state:'RECONCILE',request:commits[0].sha};
    const tree=await get('/git/trees/'+inboxHead+'?recursive=1');
    check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete recovery tree');
    if(tree.tree.some(e=>e.path===recoveryPath&&e.type==='blob')){
      const ready=JSON.parse(await file(recoveryPath,inboxHead));
      check(ready.lane===lane&&/^[a-z0-9][a-z0-9-]{1,60}$/.test(ready.id),'Invalid recovery work order');
      if(ready.parent===head){
        const path=requestPrefix+lane+'-recovery-'+ready.id+'.json';
        // Check one immutable recovery identity; never replay failed bytes.
        return {...base,state:'RECOVERY_READY',recoveryId:ready.id,path,payload:ready,origin:{...origin,recoveryId:ready.id}};
      }
    }
    return {...base,state:options.inspectOnly?'NO_REQUEST_FOUND':'NEEDS_AUTHOR'};
  }
  const normal=await evidence(normalPath);
  if (normal) return normal;
  let ready=null;
  if (mode==='start'||mode==='recover'||mode==='inspect') {
    const tree=await get('/git/trees/'+inboxHead+'?recursive=1');
    check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete recovery tree');
    if (tree.tree.some(e=>e.path===recoveryPath&&e.type==='blob')) {
      ready=JSON.parse(await file(recoveryPath,inboxHead));
      check(ready.lane===lane && /^[a-z0-9][a-z0-9-]{1,60}$/.test(ready.id),'Invalid recovery work order');
      const done=await evidence(prefix+lane+'-recovery-'+ready.id+'.json');
      if (done) return done;
    }
  }
  if (mode==='inspect') return {lane,slot,head,state:'NO_REQUEST_FOUND',schedulerStatus:run?.recorded_status||'UNKNOWN',recoveryReady:ready?.parent===head,runtime:'UNVERIFIED'};
  const payload=options.payload || ((mode==='start'||mode==='recover')&&ready?.parent===head?ready:null);
  if (!payload) return {lane,slot,head,state:'NEEDS_AUTHOR',previousRun:run?.recorded_status||'UNKNOWN',reason:ready?'Prepared work order is stale; author against the live parent':'No prepared edit; author one owned change now'};
  check(payload.lane===lane && (payload.kind==='edit'||payload.kind==='compose'),'Wrong request lane or kind');
  check(typeof payload.message==='string'&&payload.message.trim()&&payload.message.length<=200&&!/[\r\n\0]/.test(payload.message),'Invalid message');
  const path=options.payload ? normalPath : prefix+lane+'-recovery-'+ready.id+'.json';
  // A prepared work order has one immutable request path, including across slots.
  // A failed request is never silently replayed with identical bytes.
  const existing=await history(path);
  if (existing.length) return {lane,slot,head,state:'REPAIR_OR_RECONCILE',request:existing[0].sha,reason:'Work order was already submitted; inspect its exact workflow before authoring a corrected edit'};
  if (payload.kind==='edit') {
    check(lane!=='integration'&&payload.parent===head&&Array.isArray(payload.edits)&&payload.edits.length>0&&payload.edits.length<=80,'Stale or invalid edit parent');
    const byPath=new Map();
    for (const e of payload.edits) {
      const prod=/^ios\/MP3Shelf\/(?:Models|Services|Views)\/([A-Za-z0-9_]+)\.swift$/.exec(e.path);
      const test=/^ios\/Tests\/([A-Za-z0-9_]+Tests)\.swift$/.exec(e.path);
      check((prod&&sourceNames.test(prod[1]))||(test&&testNames.test(test[1])),'Outside lane ownership: '+e.path);
      check(typeof e.after==='string'&&(typeof e.before==='string'||e.before===null)&&e.after!==e.before,'Invalid text replacement');
      if (!byPath.has(e.path)) byPath.set(e.path,[]);
      byPath.get(e.path).push(e);
    }
    check([...byPath.keys()].some(p=>p.startsWith('ios/MP3Shelf/')),'Production change required');
    const tree=await get('/git/trees/'+head+'?recursive=1');
    check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete lane tree');
    for (const [p,edits] of byPath) {
      const entry=tree.tree.find(e=>e.path===p);
      check(!entry||entry.mode==='100644','Unexpected file mode');
      let text=entry?await file(p,head):'';
      const original=text;
      for (const e of edits) {
        if (e.before===null) {check(!entry&&edits.length===1&&e.after.length,'New file collision');text=e.after;continue;}
        const i=text.indexOf(e.before);
        check(e.before.length&&i>=0&&text.indexOf(e.before,i+1)<0,'Missing or ambiguous anchor: '+p);
        text=text.slice(0,i)+e.after+text.slice(i+e.before.length);
      }
      check(text!==original,'No source change: '+p);
    }
  } else {
    check(lane==='integration'&&Object.hasOwn(roles,payload.sourceLane)&&payload.sourceLane!=='integration'&&sha.test(payload.source),'Invalid composition');
    const worker=await headOf(roles[payload.sourceLane][0]);
    check(worker===payload.source||(await get('/compare/'+payload.source+'...'+worker)).status==='ahead','Composition source outside worker history');
  }
  // Do not start new hosted work while a prior request is queued or running.
  const runs=await workflowRuns();
  if (runs.some(r=>r.name==='MP3 Shelf draft delivery'&&r.status!=='completed')) return {lane,slot,head,state:'WAIT_ACTIVE_DELIVERY'};
  const [info,main,prs]=await Promise.all([get(''),headOf('main'),get('/pulls?state=open&per_page=100')]);
  check(info.private===false&&Array.isArray(prs)&&prs.length<100&&!prs.some(p=>[inbox,branch].includes(p.head?.ref)||[inbox,branch].includes(p.base?.ref)),'Public CI or non-PR delivery policy not established');
  for (const rev of new Set([main,inboxHead])) {
    const tree=await get('/git/trees/'+rev+'?recursive=1');
    check(Array.isArray(tree.tree)&&!tree.truncated,'Incomplete workflow tree');
    for (const e of tree.tree.filter(x=>/^\.github\/workflows\/[^/]+\.ya?ml$/.test(x.path))) {
      const y=await file(e.path,rev);
      const block=/^on:\s*\n((?:[ \t]+[^\n]*\n?)*)/m.exec(y)?.[1]||'';
      if (rev===inboxHead&&e.path==='.github/workflows/mp3-shelf-delivery.yml') {
        check(block.trim()==="push:\n    branches: [agent/mp3-native-integration-delivery]\n    paths: ['ios/automation/requests/*.json']" && [...y.matchAll(/^\s*runs-on:\s*(.+)$/gm)].length===2 && [...y.matchAll(/^\s*runs-on:\s*(.+)$/gm)].every(m=>m[1].trim()==='ubuntu-24.04') && y.includes('github.event.repository.private == false'),'Review active delivery workflow before submitting');
      } else check(/^\s*workflow_dispatch:\s*(?:\n|$)/.test(block)&&!/^  (?:push|pull_request_target|schedule|issue_comment|workflow_run):/m.test(block),'Unreviewed workflow trigger: '+e.path);
    }
  }
  check(await headOf(branch)===head&&await headOf(inbox)===inboxHead,'Ref changed; refresh and retry safely');
  const origin={kind:options.manualRecovery?'manual-recovery':active?'scheduled':'unattributed',slot,...(active&&run.id?{runId:run.id}:{}),...(!options.payload&&ready?{recoveryId:ready.id}:{})};
  const body={kind:payload.kind,lane,parent:payload.parent,message:payload.message,...(payload.kind==='edit'?{edits:payload.edits}:{sourceLane:payload.sourceLane,source:payload.source}),origin};
  let commit;
  try { commit=result(await tools.mcp__GitHub__create_file({repository_full_name:repo,branch:inbox,path,content:JSON.stringify(body,null,2)+'\n',message:'Request '+lane+': '+payload.message})).commit_sha; }
  catch (err) {
    // A lost response may follow a successful write. Read back before retrying.
    const fresh=await headOf(inbox);
    const list=await get('/commits?sha='+encodeURIComponent(fresh)+'&path='+encodeURIComponent(path)+'&per_page=1');
    if (!list.length) throw err;
    commit=list[0].sha;
  }
  check(sha.test(commit),'Request commit identity missing');
  const remote=await get('/commits/'+commit);
  check(remote.parents?.length===1&&remote.files?.length===1&&remote.files[0].filename===path&&remote.files[0].status==='added','Request scope mismatch');
  check(JSON.stringify(JSON.parse(await file(path,commit)))===JSON.stringify(body),'Request content readback mismatch');
  return {lane,slot,head,state:'QUEUED',request:commit,path,origin:origin.kind,runtime:'UNVERIFIED'};
})
