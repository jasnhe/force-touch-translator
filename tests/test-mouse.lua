local file=assert(io.open('forcetouchtranslator.lua'));local source=file:read('*a');file:close()
-- Exercise the actual shortcut code with deterministic timers and AX selection.
local start=assert(source:find('local function translateAtPosition',1,true))
local finish=assert(source:find('-- MAIN EVENT TAP (FORCE TOUCH)',start,true))
local block=source:sub(start,finish-1)
local callback, pressed, released, flags, got, alerts
local nativeText='今晚想见你'
local selectedPreference, fallback
local deleted=0
local AppState={requestId=0}
local CONFIG={_ignoredSet={},mouseShortcut={mods={'ctrl','alt','cmd'},key='t'}}
local hs={application={frontmostApplication=function()return{name=function()return'Test' end}end},mouse={absolutePosition=function()return{x=30,y=40}end},eventtap={checkKeyboardModifiers=function()return flags or {}end},timer={doAfter=function(_,fn)callback=fn;return{stop=function()callback=nil end}end},hotkey={bind=function(mods,key,down,up)assert(key=='t' and #mods==3);pressed=down;released=up;return{}end},alert={show=function(s)alerts=s end}}
local env={AppState=AppState,CONFIG=CONFIG,hs=hs,stopAndNil=function()callback=nil end,deleteAndNil=function()deleted=deleted+1 end,destroyBubble=function()end,tryNativeAXExtraction=function(pos,prefer)selectedPreference=prefer;return nativeText end,translateAndShow=function(text,pos)got={text=text,pos=pos}end,fallbackExtractionAndTranslate=function(pos)fallback=pos end}
setmetatable(env,{__index=_G})
assert(load(block,'shortcut','t',env))()
pressed();released();assert(not got);callback();assert(got.text==nativeText and selectedPreference==true and got.pos.x==30)
got=nil;flags={cmd=true};pressed();released();callback();assert(not got);flags={};callback();assert(got)
nativeText=nil;fallback=nil;pressed();released();callback();assert(fallback.x==30)
-- A newer request or quit must cancel pending extraction.
fallback=nil;pressed();released();AppState.requestId=AppState.requestId+1;callback();assert(not fallback)
pressed();released();AppState.shortcutHotkey=nil;callback();assert(not fallback)
-- Ignored applications leave their actions alone.
AppState.shortcutHotkey={};CONFIG._ignoredSet.Test=true;callback=nil;released();assert(callback==nil)
-- The extraction function itself must honor any deliberate Chinese selection.
local a=assert(source:find('local function tryNativeAXExtraction(',1,true))
local b=assert(source:find('local function translateAndShow(',a,true))
local e={CONFIG={_nativeBlacklistSet={}},hs={axuielement={systemWideElement=function()return{attributeValue=function()return{attributeValue=function()return'今晚想见你' end}end}end},application={frontmostApplication=function()return{name=function()return'Test'end}end}}}
setmetatable(e,{__index=_G})
local extract=assert(load(source:sub(a,b-1)..'\nreturn tryNativeAXExtraction','extract','t',e))()
assert(extract({x=0,y=0},true)=='今晚想见你')
print('PASS: keyboard binding, selection priority, Chinese selection, modifier release, fallback, stale requests, quit cancellation, ignored apps.')
