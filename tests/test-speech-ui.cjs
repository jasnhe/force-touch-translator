const fs=require('fs'),vm=require('vm'),assert=require('assert');
const lua=fs.readFileSync('forcetouchtranslator.lua','utf8');
const js=lua.match(/local SHARED_JS = \[=\[([\s\S]*?)\]=\]/)[1];
const els=Object.fromEntries(['sourceText','translatedText','sourcePinyin','targetPinyin','sourceLang','targetLang','dictContainer','dictContent','accountState','connectClaude','disconnectClaude','providerSelect','accountControls','sourceSpeech','targetSpeech'].map(id=>[id,{innerText:'',textContent:'',innerHTML:'',value:'',hidden:true,tagName:'DIV',style:{},appendChild(){}}]));
els.providerSelect.value='ai';
const posts=[];
const context=vm.createContext({window:{_fttView:'bubble',webkit:{messageHandlers:{ftt:{postMessage:b=>posts.push(b)}}}},document:{getElementById:id=>els[id],querySelector:()=>({style:{},offsetHeight:400}),createElement:()=>({appendChild(){}})},setTimeout,clearTimeout});
vm.runInContext(js,context);
for(const [text,sl,tl] of [['你好','zh-CN','en'],['我累 but happy','zh-CN','en'],['See you tomorrow.','auto','zh-CN'],['hello','auto','zh-CN'],['𠀀','zh-CN','en'],['123 😀','auto','en']]){
 const d=context.translationDirection(text);assert.equal(d.sl,sl);assert.equal(d.tl,tl);
}
const data={sentences:[{trans:'我们明天见。',translit:'Wǒmen míngtiān jiàn.'}]};
context.updateBubbleContent('See you tomorrow.',data.sentences[0].trans,JSON.stringify(data));
assert.equal(els.targetPinyin.hidden,false);assert.match(els.targetPinyin.textContent,/Wǒ/);assert.equal(els.sourcePinyin.hidden,true);
context.receiveClaudeState({session:{status:'connected',sharing:true,identity:{email:'example@example.com'}}});
assert.equal(els.connectClaude.hidden,true);assert.equal(els.disconnectClaude.hidden,false);assert.match(els.accountState.textContent,/Using your Claude plan/);
context.receiveClaudeState({session:{status:'disconnected',sharing:false}});assert.equal(els.connectClaude.hidden,false);
(async()=>{
 els.sourceLang.value='auto';els.sourceText.innerText='See you tomorrow.';
 const promise=context.translateText();const request=posts.findLast(p=>p.action==='translate');
 assert.equal(request.provider,'ai'); assert.equal(request.sl,'auto');assert.equal(request.tl,'zh-CN');assert.equal(request.view,'bubble');
 context.receiveAITranslation(request.id,{ok:true,data});await promise;
 assert.equal(els.translatedText.innerText,'我们明天见。');assert.match(els.targetPinyin.textContent,/Wǒ/);
 const old=context.translateText();const stale=posts.findLast(p=>p.action==='translate');
 context.updateBubbleContent('你好','Hello',JSON.stringify({sentences:[{trans:'Hello',src_translit:'Nǐ hǎo'}]}));
 context.receiveAITranslation(stale.id,{ok:true,data});await old;
 assert.equal(els.translatedText.innerText,'Hello');assert.equal(els.targetPinyin.hidden,true);assert.equal(els.sourcePinyin.textContent,'Nǐ hǎo');
 els.sourceLang.value='en';els.targetLang.value='fr';
 const manual=context.translateText();const m=posts.findLast(p=>p.action==='translate');assert.equal(m.tl,'fr');
 context.receiveAITranslation(m.id,{ok:false,error:'Usage limit reached'});await manual;assert.match(els.translatedText.innerText,/Usage limit reached/);
 context.connectClaude();assert.equal(els.connectClaude.disabled,true);assert.equal(posts.at(-1).action,'claude_connect');

 assert.equal(els.sourceSpeech.hidden,false);assert.equal(els.targetSpeech.hidden,true);
 context.speakChinese('source',true);assert.equal(posts.at(-1).action,'speak');assert.equal(posts.at(-1).text,'你好');assert.equal(posts.at(-1).slow,true);
 context.stopPronunciation();assert.equal(posts.at(-1).action,'speech_stop');
 const before=posts.length;context.speakChinese('target');assert.equal(posts.length,before);
 const gStart=posts.length;els.providerSelect.value='google';context.refreshProviderControls();assert.equal(els.accountControls.hidden,true);assert.equal(posts.length,gStart);
 els.sourceText.innerText='Hello';const google=context.translateText();const g=posts.findLast(p=>p.action==='translate');assert.equal(g.provider,'google');context.receiveAITranslation(g.id,{ok:true,data});await google;
 assert.equal(els.sourceSpeech.hidden,true);assert.equal(els.targetSpeech.hidden,false);
 console.log('PASS: embedded UI routing, native IPC, account controls, source/target pinyin, stale responses, manual target, errors.');
})().catch(e=>{console.error(e);process.exitCode=1});
