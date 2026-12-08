local f=assert(io.open('forcetouchtranslator.lua')); local source=f:read('*a'); f:close()
local a=assert(source:find('local function toggleMenubar()',1,true))
local b=assert(source:find('AppState.menubar:setClickCallback',a,true))
local point, click, closed, live={x=0,y=0},nil,0,nil
local icon={x=500,y=0,w=20,h=24}
local view={}
function view:frame(value) if value then live=value else return live end end
for _,name in ipairs({'windowStyle','transparent','level','allowTextEntry','html','show','bringToFront'}) do view[name]=function()return view end end
local state={menubar={frame=function()return icon end}}
local hs={application={frontmostApplication=function()return{}end},geometry={rect=function(x,y,w,h)return{x=x,y=y,w=w,h=h}end},mouse={absolutePosition=function()return point end,getCurrentScreen=function()return{frame=function()return{x=0,y=0,w=1500,h=900}end}end},webview={new=function(rect)live=rect;return view end},drawing={windowLevels={popUpMenu=1}},timer={doAfter=function()end},eventtap={event={types={leftMouseDown=1,rightMouseDown=2}},new=function(_,fn)click=fn;return{start=function()end}end}}
local env=setmetatable({AppState=state,hs=hs,CONFIG={menubarSize={w=350,h=320}},buildMenubarHTML=function()return''end,destroyMenubar=function()closed=closed+1;state.menubarWebview=nil end},{__index=_G})
local toggle=assert(load(source:sub(a,b-1)..'\nreturn toggleMenubar','menubar','t',env))()
toggle()
-- A Listen click below the original 320px height must keep the grown panel open.
live.h=420;point={x=live.x+30,y=live.y+380};assert(click()==false and closed==0,'expanded Listen click closed panel')
-- Follow current position and width as well as height.
live.x=700;live.w=400;point={x=1090,y=live.y+400};click();assert(closed==0)
-- The menu icon is handled by its own toggle callback.
point={x=510,y=12};click();assert(closed==0)
-- A true outside click must still dismiss.
point={x=50,y=500};click();assert(closed==1)
-- A queued click after dismissal is harmless.
click();assert(closed==1)
print('PASS: expanded Listen controls, live panel bounds, icon clicks, outside dismissal, queued clicks.')
