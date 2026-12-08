// ForceTouchTranslator: Claude provider via Claude Code in headless (print) mode.
// Uses the Claude subscription Claude Code is signed in with. No API key, no stored tokens here:
// Claude Code keeps its own login in macOS Keychain.
import {spawn,execFile} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
import {access,constants} from 'node:fs/promises';
import {translate} from './translation.mjs';

const directory = dirname(fileURLToPath(import.meta.url));
const home = process.env.HOME || '';
const sandbox = join(directory,'sandbox'); // empty folder: no CLAUDE.md or project settings are picked up
const signInScript = join(directory,'sign-in.command');
const MODEL = process.env.FTT_CLAUDE_MODEL || 'haiku';
const candidates = [process.env.FTT_CLAUDE_PATH, join(home,'.local/bin/claude'), '/opt/homebrew/bin/claude', '/usr/local/bin/claude'].filter(Boolean);
const childEnv = {...process.env, PATH:[join(home,'.local/bin'),'/opt/homebrew/bin','/usr/local/bin','/usr/bin','/bin','/usr/sbin','/sbin'].join(':')};

class LocalError extends Error {}

async function findClaude() {
  for (const path of candidates) { try { await access(path,constants.X_OK); return path; } catch { /* try next */ } }
  return null;
}
function run(file,args,{input='',timeout=30000}={}) {
  return new Promise(resolve=>{
    const child=spawn(file,args,{cwd:sandbox,env:childEnv,stdio:['pipe','pipe','pipe']});
    let stdout='',stderr='',done=false;
    const timer=setTimeout(()=>{ if(!done){ child.kill('SIGTERM'); } },timeout);
    child.stdout.on('data',d=>{ stdout+=d; if(stdout.length>2_000_000) child.kill('SIGTERM'); });
    child.stderr.on('data',d=>{ stderr+=d; if(stderr.length>200_000) stderr=stderr.slice(-100_000); });
    child.on('error',()=>{ done=true; clearTimeout(timer); resolve({code:-1,stdout,stderr,timedOut:false}); });
    child.on('close',(code,signal)=>{ done=true; clearTimeout(timer); resolve({code,stdout,stderr,timedOut:signal==='SIGTERM'}); });
    child.stdin.on('error',()=>{}); child.stdin.end(input);
  });
}
async function session() {
  const claude=await findClaude();
  if(!claude) return {status:'disconnected',sharing:false,installed:false};
  const result=await run(claude,['auth','status'],{timeout:20000});
  let info={}; try { info=JSON.parse(result.stdout); } catch { /* older output */ }
  const loggedIn=result.code===0 && info.authMethod!=='none';
  const email=info.email || info.account?.email || info.emailAddress || info.account?.emailAddress || '';
  return {status:loggedIn?'connected':'disconnected',sharing:loggedIn,installed:true,
    method:typeof info.authMethod==='string'?info.authMethod:'',identity:email?{email}:undefined};
}
async function connect() {
  const current=await session();
  if(current.status==='connected') return current;
  // Opens Terminal so the user installs (if needed) and signs in themselves.
  await new Promise((resolve,reject)=>execFile('/usr/bin/open',[signInScript],e=>e?reject(new LocalError('Could not open Terminal for Claude sign-in.')):resolve()));
  const deadline=Date.now()+10*60*1000;
  while(Date.now()<deadline) {
    await new Promise(r=>setTimeout(r,4000));
    const s=await session();
    if(s.status==='connected') return s;
  }
  throw new LocalError('Claude sign-in timed out. Finish signing in in Terminal, then try again.');
}
async function disconnect() {
  const claude=await findClaude();
  if(claude) await run(claude,['auth','logout'],{timeout:20000});
  return session();
}
async function askClaude({instructions,text}) {
  const claude=await findClaude();
  if(!claude) throw new LocalError('Claude Code is not installed. Use Set up Claude below.');
  const args=['-p','--model',MODEL,'--output-format','json',
    '--system-prompt',instructions,
    '--tools','','--disallowedTools','mcp__*','--strict-mcp-config',
    '--disable-slash-commands','--no-session-persistence','--max-turns','1','--permission-prompts','none'];
  // Selected text goes through stdin, never the command line.
  const result=await run(claude,args,{input:text,timeout:90000});
  if(result.timedOut) throw new LocalError('Claude took too long. Please try again.');
  let out; try { out=JSON.parse(result.stdout); } catch { out=null; }
  if(!out || out.is_error || out.subtype!=='success' || typeof out.result!=='string') {
    const msg=String((out && out.result) || result.stderr || '').trim();
    if(/log ?in|logged in|auth|credential/i.test(msg)) throw new LocalError('Connect Claude using Set up Claude below.');
    if(/limit|quota|rate|overloaded|usage/i.test(msg)) throw new LocalError('Claude usage limit reached for now. Switch to Google or try later.');
    if(/unknown option|unrecognized|invalid/i.test(msg)) throw new LocalError('Claude Code needs updating: run "claude update" in Terminal.');
    throw new LocalError('Claude could not complete the translation. Please try again.');
  }
  return out.result;
}
async function readInput() {
  let text='';
  for await (const chunk of process.stdin) { text+=chunk; if(text.length>100000) throw new LocalError('The selected text is too long.'); }
  try { return JSON.parse(text); } catch { throw new LocalError('The translation request could not be read.'); }
}
try {
  const mode=process.argv[2];
  let result;
  if(mode==='connect') result={session:await connect()};
  else if(mode==='status') result={session:await session()};
  else if(mode==='disconnect') result={session:await disconnect()};
  else if(mode==='translate') result={data:await translate(askClaude,await readInput())};
  else throw new LocalError('Unknown translator action.');
  process.stdout.write(JSON.stringify({ok:true,...result}));
} catch(error) {
  const local=error instanceof LocalError || (error instanceof Error && /^(Select some text|Claude returned)/.test(error.message));
  process.stdout.write(JSON.stringify({ok:false,error:local?error.message:'The Claude connection could not complete. Please try again.',code:'translator_error'}));
  process.exitCode=1;
}
