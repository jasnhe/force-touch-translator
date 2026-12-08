// Runs helper.mjs against a fake `claude` binary to check CLI flags, stdin use, parsing and error mapping.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,writeFileSync,chmodSync,readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';import {join} from 'node:path';
const dir=mkdtempSync(join(tmpdir(),'fakeclaude-'));const fake=join(dir,'claude');const log=join(dir,'log');
writeFileSync(fake,`#!/usr/bin/env node
const fs=require('fs');const args=process.argv.slice(2);const mode=process.env.FAKE_MODE;
if(args[0]==='auth'&&args[1]==='status'){ if(mode==='loggedout'){console.log(JSON.stringify({loggedIn:false,authMethod:'none'}));process.exit(1);} console.log(JSON.stringify({loggedIn:true,authMethod:'claude.ai',email:'j@example.com'}));process.exit(0);}
let input='';process.stdin.on('data',d=>input+=d).on('end',()=>{
 fs.writeFileSync(${JSON.stringify(log)},JSON.stringify({args,input,cwd:process.cwd()}));
 if(mode==='limit'){console.log(JSON.stringify({type:'result',subtype:'success',is_error:true,result:'Claude usage limit reached'}));return;}
 if(mode==='login'){console.log(JSON.stringify({type:'result',subtype:'success',is_error:true,result:'Not logged in · Please run /login'}));return;}
 console.log(JSON.stringify({type:'result',subtype:'success',is_error:false,result:JSON.stringify({translation:'明天见',source_pinyin:'',target_pinyin:'Míngtiān jiàn'})}));
});`);chmodSync(fake,0o755);
const helper=new URL('../claude-helper/helper.mjs',import.meta.url).pathname;
const call=(mode,input,fakeMode)=>JSON.parse(spawnSync(process.execPath,[helper,mode],{input:input?JSON.stringify(input):'',env:{...process.env,FTT_CLAUDE_PATH:fake,FAKE_MODE:fakeMode||''},encoding:'utf8'}).stdout);
let r=call('status');assert.equal(r.session.status,'connected');assert.equal(r.session.identity.email,'j@example.com');
r=call('status',null,'loggedout');assert.equal(r.session.status,'disconnected');
r=call('translate',{text:'See you tomorrow',sl:'auto',tl:'zh-CN'});
assert.equal(r.ok,true);assert.equal(r.data.sentences[0].trans,'明天见');assert.equal(r.data.sentences[0].translit,'Míngtiān jiàn');
const seen=JSON.parse(readFileSync(log,'utf8'));
assert.equal(seen.input,'See you tomorrow');assert(!seen.args.includes('See you tomorrow'),'text must not be in argv');
for(const f of ['-p','--system-prompt','--no-session-persistence','--strict-mcp-config']) assert(seen.args.includes(f),f);
assert.equal(seen.args[seen.args.indexOf('--model')+1],'haiku');assert.equal(seen.args[seen.args.indexOf('--tools')+1],'');
assert.match(seen.cwd,/claude-helper\/sandbox$/);
r=call('translate',{text:'hi',sl:'auto',tl:'zh-CN'},'limit');assert.equal(r.ok,false);assert.match(r.error,/usage limit/);
r=call('translate',{text:'hi',sl:'auto',tl:'zh-CN'},'login');assert.equal(r.ok,false);assert.match(r.error,/Set up Claude/);
r=call('translate',{text:'',sl:'auto',tl:'zh-CN'});assert.equal(r.ok,false);assert.match(r.error,/Select some text/);
console.log('PASS: Claude helper status, stdin-only text, CLI flags, sandbox cwd, result parsing, limit/login errors.');
