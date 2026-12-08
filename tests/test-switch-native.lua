local tasks, callbacks, views, results, httpRequests = {}, {}, {}, {}, {}
local clock=1000
local storedProvider
local encoded={}
local function encode(value)
 if value[1] then return table.concat(value,"\0") end
 local key="json"..tostring(#results+1);results[#results+1]=value;return key
end
local function object()
 return setmetatable({}, {__index=function(self,key)
  return function(_,value)
   if key=='setCallback' then callbacks[#callbacks+1]=value end
   if key=='evaluateJavaScript' then self.javascript=value end
   if key=='html' then self.htmlValue=value end
   if key=='frame' and not value then return {x=0,y=0,w=350,h=420} end
   return self
  end
 end})
end
hs={
 hotkey={bind=function() return object() end},
 settings={get=function() return nil end,set=function(_,v) storedProvider=v end},
 http={doAsyncRequest=function(url,method,body,headers,callback) httpRequests[#httpRequests+1]={url=url,body=body,callback=callback} end},
 json={encode=encode,decode=function(value) return assert(results[value]) end},
 task={new=function(path,callback,args)
  local task={path=path,callback=callback,args=args}
  function task:setInput(value) self.input=value end
  function task:setEnvironment(value) self.env=value end
  function task:start() return self end
  tasks[#tasks+1]=task;return task
 end},
 webview={usercontent={new=object},new=function() local view=object();views[#views+1]=view;return view end},
 eventtap={event={types={gesture=1}},new=object},timer={doEvery=object,secondsSinceEpoch=function() return clock end},
 caffeinate={watcher={new=object}},menubar={new=object},
 image={imageFromURL=object},alert={show=function() end},
 geometry={rect=function(...) return {...} end},drawing={windowLevels={popUpMenu=1}},
 screen={find=function() return {frame=function() return {x=0,y=0,w=1500,h=900} end} end},
 urlevent={openURL=function() end},mouse={getCurrentScreen=function()end}
}
local file=assert(io.open('forcetouchtranslator.lua'));local source=file:read('*a');file:close()
local app=assert(load(source..'\nreturn {translate=translateAndShow,state=AppState,hide=destroyBubble,connect=connectClaude,run=runTranslation}'))()
assert(app.state.provider=='google')
app.translate('See you tomorrow.',{x=20,y=20})
assert(#tasks==0 and #httpRequests==1)
assert(httpRequests[1].url:find('sl=auto&tl=zh%-CN'))
results.google={sentences={{trans='明天见。',translit='Míngtiān jiàn.'}}}
httpRequests[1].callback(200,'google')
assert(#views==1 and views[1].javascript:find('明天见。',1,true))
app.translate('See you tomorrow.',{x=20,y=20})
assert(#httpRequests==1, 'cache did not prevent duplicate network request')
app.state.provider='ai'
app.translate('See you tomorrow.',{x=20,y=20})
assert(#tasks==1 and tasks[1].args[2]=='translate','providers must not share cached translations')
results.success={ok=true,data={sentences={{trans='我们明天见。',translit='Wǒmen míngtiān jiàn.'}}}}
tasks[1].callback(0,'success')
app.translate('See you tomorrow.',{x=20,y=20});assert(#tasks==1,'AI cache missed')
clock=clock+1801
app.translate('See you tomorrow.',{x=20,y=20});assert(#tasks==2,'expired AI cache was reused')
local task=tasks[#tasks];app.hide();local before=views[1].javascript;task.callback(0,'success');assert(views[1].javascript==before)
local count=0
app.run('google',{text='你好',sl='zh-CN',tl='en'},function() count=count+1 end)
app.run('google',{text='你好',sl='zh-CN',tl='en'},function() count=count+1 end)
assert(#httpRequests==2,'duplicate in-flight requests were not coalesced')
httpRequests[2].callback(200,'google');assert(count==2)
callbacks[1]({body={action='set_provider',provider='ai'}});assert(storedProvider=='ai')
callbacks[1]({body={action='set_provider',provider='invalid'}});assert(storedProvider=='ai')
app.run('google',{text='error',sl='auto',tl='en'},function(result) assert(not result.ok) end)
httpRequests[#httpRequests].callback(429,'')
local oldCount=#httpRequests
app.run('google',{text='error',sl='auto',tl='en'},function() end)
assert(#httpRequests==oldCount+1,'errors should not be cached')
print('PASS: full Lua startup, Google/AI routing, immediate popup, provider persistence, cache isolation, expiry, duplicate requests, dismissal, errors.')
