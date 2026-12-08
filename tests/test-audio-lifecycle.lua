local f=assert(io.open('forcetouchtranslator.lua'));local source=f:read('*a');f:close()
local a=assert(source:find('local function speechStatus',1,true));local b=assert(source:find('local function destroyBubble(',a,true))
local tasks,states,alerts={}, {}, {}
local results={good={ok=true,voice='Lili',quality=3},bad={ok=false,error='No audio'}}
local state={bubbleWebview={evaluateJavaScript=function(_,s)states[#states+1]=s end}}
local hs={json={encode=function(v)return tostring(v.message or 'payload')end,decode=function(s)return assert(results[s])end},alert={show=function(s)alerts[#alerts+1]=s end},task={new=function(path,callback,args)
 local t={path=path,callback=callback,args=args,running=false}
 function t:start()self.running=true;return self end
 function t:setInput(v)self.input=v end
 function t:isRunning()return self.running end
 function t:terminate()self.running=false;self.terminated=true end
 tasks[#tasks+1]=t;return t
end}}
local env=setmetatable({AppState=state,hs=hs,containsChinese=function(s)return s:find('你好',1,true)~=nil end},{__index=_G})
local speech=assert(load(source:sub(a,b-1)..'\nreturn {speak=speakChinese,stop=stopSpeech}','audio','t',env))()
speech.speak('你好',false);assert(#tasks==1 and tasks[1].path:find('pronunciation%-helper'))
local old=tasks[1];speech.speak('你好',true);assert(old.terminated and #tasks==2)
old.callback(0,'good');assert(#tasks==2,'cancelled synthesis started audio')
tasks[2].callback(0,'good');assert(#tasks==3 and tasks[3].path=='/usr/bin/afplay')
assert(states[#states]:find('Premium',1,true))
local player=tasks[3];speech.stop();assert(player.terminated and not state.speechFile)
player.callback(0);assert(states[#states]:find('Stopped',1,true),'old callback changed new status')
speech.speak('你好',false);tasks[#tasks].callback(0,'bad');assert(alerts[#alerts]=='No audio')
local count=#tasks;speech.speak('English',false);assert(#tasks==count)
print('PASS: isolated rendering/playback, rapid repeat cancellation, stale callback rejection, premium voice status, explicit errors, cleanup, non-Chinese guard.')
