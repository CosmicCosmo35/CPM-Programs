local CE_VERSION = "1.2"

local C = {
    bg=colors.black, panel=colors.gray, panelDark=colors.black,
    accent=colors.magenta, accentDim=colors.purple, text=colors.white,
    dim=colors.lightGray, success=colors.lime, warn=colors.yellow,
    danger=colors.red, orange=colors.orange, purple=colors.purple,
    pink=colors.pink, edBg=colors.black, edFg=colors.white,
    canvas=colors.gray, canvasDim=colors.black,
    spriteEd=colors.black,
}
local W,H = term.getSize()

local project = {
    name   = "MyGame",
    scenes = {},
    sprites= {},
    currentScene = 1,
    modified = false,
}

local ELEM_TYPES = {"Button","Label","InputBox","Sprite"}

local ed = {
    screen      = "start",
    selectedElem= nil,
    dragging    = false,
    dragOffX    = 0, dragOffY = 0,
    held        = {},
    msg         = nil,
    msgTimer    = 0,
    scriptElem  = nil,
    scriptLines = {},
    scriptScroll= 0,
    scriptCursorX=1,
    scriptCursorY=1,
    spriteCurColor = 1,
    spriteCurX  = 1,
    spriteCurY  = 1,
    propertiesOpen = false,
    tabList        = nil,
    hideMenu       = false,
    hideStatus     = false,
}

local COMP_ELEM_METHODS = {"SetText","GetText","SetVisible","SetPosition","SetBg","SetFg","GetValue","SetValue"}
local COMP_ENGINE_CALLS = {"Print","Wait","PlayNote","Quit"}
local COMP_SCENE_CALLS  = {"ChangeScene","GetCurrentScene"}
local COMP_KEYWORDS     = {"if","elseif","else","while","end","var","OnClick","OnSceneLoad","OnTick","OnKeyPress","OnValueChange"}

local COLOR_IDS = {
    colors.white, colors.orange, colors.magenta, colors.lightBlue,
    colors.yellow, colors.lime, colors.pink, colors.gray,
    colors.lightGray, colors.cyan, colors.purple, colors.blue,
    colors.brown, colors.green, colors.red, colors.black,
}
local COLOR_NAMES = {
    "white","orange","magenta","ltBlue","yellow","lime","pink","gray",
    "ltGray","cyan","purple","blue","brown","green","red","black",
}

local function cls()
    term.setBackgroundColor(C.bg); term.clear(); term.setCursorPos(1,1)
end
local function writeAt(x,y,text,fg,bg)
    if y<1 or y>H or x<1 or x>W then return end
    term.setCursorPos(x,y)
    if fg then term.setTextColor(fg) end
    if bg then term.setBackgroundColor(bg) end
    local maxLen=W-x+1
    if #text>maxLen then text=text:sub(1,maxLen) end
    term.write(text)
end
local function fillRect(x,y,w,h,bg,fg,ch)
    ch=ch or " "; fg=fg or C.text
    for row=y,y+h-1 do
        if row>=1 and row<=H then
            term.setCursorPos(x,row); term.setBackgroundColor(bg)
            term.setTextColor(fg)
            local line=string.rep(ch,math.min(w,W-x+1))
            term.write(line)
        end
    end
end
local function pad(s,l) s=tostring(s); if #s>=l then return s:sub(1,l) end; return s..string.rep(" ",l-#s) end
local function rpad(s,l) s=tostring(s); if #s>=l then return s:sub(1,l) end; return string.rep(" ",l-#s)..s end
local function centre(s,l) s=tostring(s); if #s>=l then return s:sub(1,l) end; local sp=l-#s; return string.rep(" ",math.floor(sp/2))..s..string.rep(" ",math.ceil(sp/2)) end
local function setMsg(m,k) ed.msg={text=m,kind=k or "info"}; ed.msgTimer=4 end

local function currentScene()
    return project.scenes[project.currentScene]
end

local PAINT_HEX = "0123456789abcdef"
local paintCache = {}
local function parsePaintData(data)
    if not data then return nil end
    local lines = {}
    for line in (data.."\n"):gmatch("(.-)\n") do
        lines[#lines+1] = line:gsub("\r$","")
    end
    if #lines>0 and lines[1]:sub(1,2)=="--" then table.remove(lines,1) end
    local img={}
    for _,line in ipairs(lines) do
        local row={}
        for x=1,#line do
            local n=PAINT_HEX:find(line:sub(x,x),1,true)
            row[x]=n and 2^(n-1) or 0
        end
        table.insert(img,row)
    end
    return img
end
local function loadPaintImage(path)
    if paintCache[path] ~= nil then return paintCache[path] end
    if not path or path=="" or not fs.exists(path) then paintCache[path]=nil return nil end
    local f=fs.open(path,"r")
    local data=f and f.readAll()
    if f then f.close() end
    local img=parsePaintData(data)
    paintCache[path]=img
    return img
end

local function blankPixels(w, h)
    local pixels={}
    for y=1,h do
        pixels[y]={}
        for x=1,w do pixels[y][x]=colors.black end
    end
    return pixels
end

local function newElement(type, x, y)
    local defaults = {
        Button   = {w=10,h=1,text="Button",bg="gray",fg="white"},
        Label    = {w=10,h=1,text="Label", bg="black",fg="white"},
        InputBox = {w=12,h=1,text="",     bg="lightGray",fg="black"},
        Sprite   = {w=4, h=4},
    }
    local d = defaults[type] or defaults.Label
    local e = {
        type=type, name=type.."1",
        x=x, y=y, w=d.w, h=d.h,
        text=d.text or "",
        bg=d.bg or "black", fg=d.fg or "white",
        script="",
        visible=true,
    }
    if type=="Sprite" then
        e.pixels=blankPixels(d.w,d.h)
    end
    return e
end

local function newScene(name)
    return {name=name, elements={}}
end

local function compileCosmicScript(src, elemName, allElems, allScenes)
    local out = {}
    local function emit(s) table.insert(out, s) end

    local elemMap = {}
    for _,e in ipairs(allElems) do
        elemMap[e.name] = "_elem_"..e.name:gsub("[^%w]","_")
    end

    local function transformExpr(expr)
        expr = expr:gsub("([A-Za-z][A-Za-z0-9_]*):([A-Za-z]+)%((.-)%)", function(obj,method,args)
            local mlow = method:lower()
            if obj == "SceneManager" then
                if mlow == "changescene" then
                    return '_CE_ChangeScene('..args..')'
                elseif mlow == "getcurrentscene" then
                    return '_CE_GetCurrentScene()'
                end
            elseif obj == "Engine" then
                if mlow == "print" then return '_CE_Print('..args..')' end
                if mlow == "wait"  then return 'sleep('..args..')' end
                if mlow == "playnote" then return '_CE_PlayNote('..args..')' end
                if mlow == "quit"  then return '_CE_Quit()' end
            elseif elemMap[obj] then
                local v = elemMap[obj]
                if mlow == "settext"     then return v..':SetText('..args..')' end
                if mlow == "gettext"     then return v..':GetText()' end
                if mlow == "setvisible"  then return v..':SetVisible('..args..')' end
                if mlow == "setposition" then return v..':SetPosition('..args..')' end
                if mlow == "setbg"       then return v..':SetBg('..args..')' end
                if mlow == "setfg"       then return v..':SetFg('..args..')' end
                if mlow == "getvalue"    then return v..':GetValue()' end
                if mlow == "setvalue"    then return v..':SetValue('..args..')' end
            end
            return obj..':'..method..'('..args..')'
        end)
        expr = expr:gsub("^var%s+", "local ")
        expr = expr:gsub("!=", "~=")
        return expr
    end

    local lines = {}
    local s = src.."\n"
    s = s:gsub("}%s*elseif%s*(%b())%s*{", "}\nelseif %1 {")
    s = s:gsub("}%s*else%s*{", "}\nelse {")
    for line in s:gmatch("([^\n]*)\n") do table.insert(lines, line) end

    local i = 1
    local function peekLine() return lines[i] or "" end
    local function nextLine() i=i+1; return lines[i-1] or "" end

    local function countBraces(line)
        local open, close = 0, 0
        local inStr = false
        for ci = 1, #line do
            local c = line:sub(ci,ci)
            if inStr then
                if c == '"' or c == "'" then inStr = false end
            elseif c == '"' or c == "'" then
                inStr = true
            elseif c == "{" then
                open = open + 1
            elseif c == "}" then
                close = close + 1
            end
        end
        return open, close
    end

    local function collectBlock(lines, start)
        local depth = 1
        local body = {}
        local bi = start
        while bi <= #lines do
            local raw = lines[bi]
            local open, close = countBraces(raw)
            depth = depth + open - close
            if depth <= 0 then
                bi = bi + 1
                break
            end
            table.insert(body, raw)
            bi = bi + 1
        end
        return body, bi
    end

    local function compileBlock(blockLines, indent)
        local blockOut = {}
        local bi = 1
        local function bemit(s) table.insert(blockOut, indent..s) end
        while bi <= #blockLines do
            local raw  = blockLines[bi]
            local line = raw:match("^%s*(.-)%s*$")
            bi = bi+1
            if line == "" or line:sub(1,2) == "--" then
                if line:sub(1,2)=="--" then bemit(line) end
            elseif line:match("^if%s*(%b())%s*{?%s*$") then
                local cond = line:match("^if%s*(%b())")
                cond = cond:sub(2,-2)
                cond = transformExpr(cond)
                bemit("if "..cond.." then")
                local inner
                inner, bi = collectBlock(blockLines, bi)
                local compiled=compileBlock(inner,indent.."  ")
                for _,cl in ipairs(compiled) do table.insert(blockOut,cl) end
                bemit("end")
            elseif line:match("^elseif%s*(%b())%s*{?%s*$") then
                local cond = line:match("^elseif%s*(%b())")
                cond = cond:sub(2,-2)
                cond = transformExpr(cond)
                blockOut[#blockOut]=indent.."elseif "..cond.." then"
                local inner
                inner, bi = collectBlock(blockLines, bi)
                local compiled=compileBlock(inner,indent.."  ")
                for _,cl in ipairs(compiled) do table.insert(blockOut,cl) end
                bemit("end")
            elseif line:match("^else%s*{?%s*$") then
                blockOut[#blockOut]=(blockOut[#blockOut] or ""):gsub("end$","else")
                local inner
                inner, bi = collectBlock(blockLines, bi)
                local compiled=compileBlock(inner,indent.."  ")
                for _,cl in ipairs(compiled) do table.insert(blockOut,cl) end
                bemit("end")
            elseif line:match("^while%s*(%b())%s*{?%s*$") then
                local cond = line:match("^while%s*(%b())")
                cond = cond:sub(2,-2)
                cond = transformExpr(cond)
                bemit("while "..cond.." do")
                local inner
                inner, bi = collectBlock(blockLines, bi)
                local compiled=compileBlock(inner,indent.."  ")
                for _,cl in ipairs(compiled) do table.insert(blockOut,cl) end
                bemit("end")
            else
                bemit(transformExpr(line))
            end
        end
        return blockOut
    end

    emit("-- Compiled CosmicScript for element: "..elemName)
    emit("local _handlers = {}")

    while i <= #lines do
        local raw  = lines[i]
        local line = raw:match("^%s*(.-)%s*$")
        i = i+1

        if line == "" or line:sub(1,2) == "--" then

        elseif line:match("^OnClick%s*{") or line == "OnClick {" or line == "OnClick{" then
            local inner
            inner, i = collectBlock(lines, i)
            emit("_handlers.OnClick = function(self)")
            local compiled=compileBlock(inner,"  ")
            for _,cl in ipairs(compiled) do emit(cl) end
            emit("end")

        elseif line:match("^OnSceneLoad%s*{") or line=="OnSceneLoad {" or line=="OnSceneLoad{" then
            local inner
            inner, i = collectBlock(lines, i)
            emit("_handlers.OnSceneLoad = function(self)")
            local compiled=compileBlock(inner,"  ")
            for _,cl in ipairs(compiled) do emit(cl) end
            emit("end")

        elseif line:match("^OnTick%s*{") or line=="OnTick {" or line=="OnTick{" then
            local inner
            inner, i = collectBlock(lines, i)
            emit("_handlers.OnTick = function(self, dt)")
            local compiled=compileBlock(inner,"  ")
            for _,cl in ipairs(compiled) do emit(cl) end
            emit("end")

        elseif line:match("^OnKeyPress%((.-)%)%s*{") then
            local keyExpr = line:match("^OnKeyPress%((.-)%)")
            keyExpr = transformExpr(keyExpr)
            local inner
            inner, i = collectBlock(lines, i)
            emit("_handlers.OnKeyPress = function(self, _key)")
            emit("  if _key == "..keyExpr.." then")
            local compiled=compileBlock(inner,"    ")
            for _,cl in ipairs(compiled) do emit(cl) end
            emit("  end")
            emit("end")

        elseif line:match("^OnValueChange%s*{") or line=="OnValueChange {" then
            local inner
            inner, i = collectBlock(lines, i)
            emit("_handlers.OnValueChange = function(self, newValue)")
            local compiled=compileBlock(inner,"  ")
            for _,cl in ipairs(compiled) do emit(cl) end
            emit("end")

        else
            emit(transformExpr(line))
        end
    end

    return table.concat(out, "\n")
end

local RUNTIME = [[
local _CE_running   = true
local _CE_scene     = nil
local _CE_scenes    = {}
local _CE_W, _CE_H  = term.getSize()
local _CE_tickRate  = 0.05
local _CE_debugLog  = {}

local _CE_COLOR_MAP = {
  white=colors.white, orange=colors.orange, magenta=colors.magenta,
  lightBlue=colors.lightBlue, yellow=colors.yellow, lime=colors.lime,
  pink=colors.pink, gray=colors.gray, lightGray=colors.lightGray,
  cyan=colors.cyan, purple=colors.purple, blue=colors.blue,
  brown=colors.brown, green=colors.green, red=colors.red,
  black=colors.black,
}
local function _CE_Col(name) return _CE_COLOR_MAP[name] or colors.white end

local _CE_PAINT_HEX = "0123456789abcdef"
local function _CE_PaintParse(data)
    local lines = {}
    for line in (data.."\n"):gmatch("(.-)\n") do
        lines[#lines+1] = line:gsub("\r$","")
    end
    if #lines>0 and lines[1]:sub(1,2)=="--" then table.remove(lines,1) end
    local img={}
    for _,line in ipairs(lines) do
        local row={}
        for x=1,#line do
            local n=_CE_PAINT_HEX:find(line:sub(x,x),1,true)
            row[x]=n and 2^(n-1) or 0
        end
        table.insert(img,row)
    end
    return img
end

local Element = {}
Element.__index = Element
function Element.new(data)
    local self = setmetatable({}, Element)
    self.name    = data.name
    self.type    = data.type
    self.x       = data.x
    self.y       = data.y
    self.w       = data.w
    self.h       = data.h
    self.text    = data.text or ""
    self.bg      = data.bg  or "black"
    self.fg      = data.fg  or "white"
    self.visible = data.visible ~= false
    self.spriteRef = data.spriteRef
    self.value   = data.text or ""
    self.handlers= {}
    return self
end
function Element:SetText(t)    self.text=tostring(t); self.value=self.text; _CE_Redraw() end
function Element:GetText()     return self.text end
function Element:SetVisible(v) self.visible=v; _CE_Redraw() end
function Element:SetPosition(x,y) self.x=x; self.y=y; _CE_Redraw() end
function Element:SetBg(c)      self.bg=c; _CE_Redraw() end
function Element:SetFg(c)      self.fg=c; _CE_Redraw() end
function Element:GetValue()    return self.value end
function Element:SetValue(v)   self.value=tostring(v); self.text=self.value; _CE_Redraw() end
function Element:Draw()
    if not self.visible then return end
    if self.type=="Button" then
        term.setCursorPos(self.x, self.y)
        term.setBackgroundColor(_CE_Col(self.bg))
        term.setTextColor(_CE_Col(self.fg))
        local label=" "..self.text.." "
        if #label>self.w then label=label:sub(1,self.w)
        else label=label..string.rep(" ",self.w-#label) end
        term.write(label:sub(1,_CE_W-self.x+1))
    elseif self.type=="Label" then
        term.setCursorPos(self.x, self.y)
        term.setBackgroundColor(_CE_Col(self.bg))
        term.setTextColor(_CE_Col(self.fg))
        local t=self.text
        if #t>self.w then t=t:sub(1,self.w)
        else t=t..string.rep(" ",self.w-#t) end
        term.write(t:sub(1,_CE_W-self.x+1))
    elseif self.type=="InputBox" then
        term.setCursorPos(self.x, self.y)
        term.setBackgroundColor(_CE_Col(self.bg))
        term.setTextColor(_CE_Col(self.fg))
        local v="["..self.value.."]"
        if #v>self.w then v=v:sub(1,self.w)
        else v=v..string.rep(" ",self.w-#v) end
        term.write(v:sub(1,_CE_W-self.x+1))
    elseif self.type=="Sprite" and self.spriteRef then
        local sp=self.spriteRef
        for sy=1,sp.height do
            if self.y+sy-1>=1 and self.y+sy-1<=_CE_H then
                term.setCursorPos(self.x, self.y+sy-1)
                for sx=1,sp.width do
                    if self.x+sx*2-2<=_CE_W then
                        term.setBackgroundColor(sp.pixels[sy][sx] or colors.black)
                        term.write("  ")
                    end
                end
            end
        end
    end
end
function Element:HitTest(x,y)
    return x>=self.x and x<self.x+self.w and y>=self.y and y<self.y+self.h
end

function _CE_Print(msg)
    table.insert(_CE_debugLog, tostring(msg))
end
function _CE_PlayNote(inst, pitch)
    if peripheral then
        for _,side in ipairs({"top","bottom","left","right","front","back"}) do
            if peripheral.isPresent(side) and peripheral.getType(side)=="speaker" then
                local spk=peripheral.wrap(side)
                if spk.playNote then spk.playNote(inst or "harp", 1, pitch or 1) end
                break
            end
        end
    end
end
function _CE_Quit() _CE_running=false end
function _CE_GetCurrentScene() return _CE_scene end

function _CE_Redraw()
    term.setBackgroundColor(colors.black); term.clear()
    local sc=_CE_scenes[_CE_scene]
    if not sc then return end
    if sc.bgImage then
        for y=1,#sc.bgImage do
            local row=sc.bgImage[y]
            if y<=_CE_H then
                for x=1,#row do
                    local col=row[x]
                    if col and col>0 and x<=_CE_W then
                        term.setCursorPos(x,y)
                        term.setBackgroundColor(col)
                        term.write(" ")
                    end
                end
            end
        end
    end
    for _,elem in ipairs(sc.elements) do elem:Draw() end
end

function _CE_ChangeScene(name)
    _CE_scene=name
    local sc=_CE_scenes[name]
    if sc and sc.background and not sc.bgImage then
        sc.bgImage=_CE_PaintParse(sc.background)
    end
    _CE_Redraw()
    if sc then
        for _,elem in ipairs(sc.elements) do
            if elem.handlers.OnSceneLoad then
                elem.handlers.OnSceneLoad(elem)
            end
        end
    end
end

function _CE_RunInputBox(elem)
    term.setCursorPos(elem.x+1, elem.y)
    term.setBackgroundColor(_CE_Col(elem.bg))
    term.setTextColor(_CE_Col(elem.fg))
    term.setCursorBlink(true)
    local v=read(nil,nil,nil,elem.value)
    term.setCursorBlink(false)
    local old=elem.value
    elem.value=v; elem.text=v
    if elem.handlers.OnValueChange and v~=old then
        elem.handlers.OnValueChange(elem, v)
    end
    _CE_Redraw()
end

function _CE_MainLoop()
    local lastTick=os.clock()
    local tickTimer=os.startTimer(_CE_tickRate)
    while _CE_running do
        local ev={os.pullEventRaw()}
        local evName=ev[1]

        if evName=="mouse_click" then
            local btn,cx,cy=ev[2],ev[3],ev[4]
            local sc=_CE_scenes[_CE_scene]
            if sc then
                for i=#sc.elements,1,-1 do
                    local elem=sc.elements[i]
                    if elem.visible and elem:HitTest(cx,cy) then
                        if elem.type=="InputBox" then
                            _CE_RunInputBox(elem)
                        elseif elem.handlers.OnClick then
                            elem.handlers.OnClick(elem)
                        end
                        break
                    end
                end
            end

        elseif evName=="key" then
            local k=ev[2]
            if k==keys.q then
                _CE_running=false; break
            end
            local sc=_CE_scenes[_CE_scene]
            if sc then
                for _,elem in ipairs(sc.elements) do
                    if elem.visible and elem.handlers.OnKeyPress then
                        elem.handlers.OnKeyPress(elem, k)
                    end
                end
            end

        elseif evName=="term_resize" then
            _CE_W,_CE_H=term.getSize()
            _CE_Redraw()

        elseif evName=="terminate" then
            break
        end

        if evName=="timer" and ev[2]==tickTimer then
            local now=os.clock()
            local dt=now-lastTick; lastTick=now
            local sc=_CE_scenes[_CE_scene]
            if sc then
                for _,elem in ipairs(sc.elements) do
                    if elem.visible and elem.handlers.OnTick then
                        elem.handlers.OnTick(elem, dt)
                    end
                end
            end
            tickTimer=os.startTimer(_CE_tickRate)
        end
    end
    term.setBackgroundColor(colors.black); term.clear()
    term.setCursorPos(1,1); term.setTextColor(colors.white)
    if #_CE_debugLog>0 then
        print("=== Debug Log ===")
        for _,l in ipairs(_CE_debugLog) do print(l) end
    end
end
]]

local function luaString(s)
    s=s:gsub("\\","\\\\"):gsub('"','\\"'):gsub("\n","\\n"):gsub("\r","\\r")
    return '"'..s..'"'
end

local function exportProject(proj, filePath)
    local out = {}
    local function emit(s) table.insert(out, s) end

    emit("-- ============================================================")
    emit("--   "..proj.name)
    emit("--   Generated by CosmicEngine v"..CE_VERSION)
    emit("-- ============================================================")
    emit("")
    emit(RUNTIME)
    emit("")

    emit("")

    emit("-- ============================================================")
    emit("--  ELEMENT FORWARD DECLARATIONS")
    emit("-- ============================================================")
    for _,scene in ipairs(proj.scenes) do
        for _,elem in ipairs(scene.elements) do
            local vname = "_elem_"..elem.name:gsub("[^%w]","_")
            emit("local "..vname)
        end
    end
    emit("")

    emit("-- ============================================================")
    emit("--  SCENES & ELEMENTS")
    emit("-- ============================================================")

    local allElems = {}
    for _,scene in ipairs(proj.scenes) do
        for _,elem in ipairs(scene.elements) do
            table.insert(allElems, elem)
        end
    end
    local allSceneNames = {}
    for _,scene in ipairs(proj.scenes) do
        table.insert(allSceneNames, scene.name)
    end

    for si,scene in ipairs(proj.scenes) do
        emit("")
        emit("-- Scene: "..scene.name)
        local sceneLine = "_CE_scenes[\""..scene.name.."\"] = { name=\""..scene.name.."\", elements={} }"
        if scene.bgImage and scene.bgImage~="" and fs.exists(scene.bgImage) then
            local bf=fs.open(scene.bgImage,"r")
            local bdata=bf and bf.readAll()
            if bf then bf.close() end
            if bdata then
                sceneLine = "_CE_scenes[\""..scene.name.."\"] = { name=\""..scene.name.."\", background="..luaString(bdata)..", elements={} }"
            end
        end
        emit(sceneLine)
        emit("do")
        emit("  local _scene = _CE_scenes[\""..scene.name.."\"]")
        emit("")

        for ei,elem in ipairs(scene.elements) do
            local vname = "_elem_"..elem.name:gsub("[^%w]","_")
            emit("  -- Element: "..elem.name.." ("..elem.type..")")
            emit("  "..vname.." = Element.new({")
            emit("    name=\""..elem.name.."\", type=\""..elem.type.."\",")
            local emitW, emitH = elem.w, elem.h
            local spPixels = nil
            if elem.type=="Sprite" and elem.pixels
            and #elem.pixels>0 and #elem.pixels[1]>0 then
                spPixels = elem.pixels
                emitW = #spPixels[1] * 2
                emitH = #spPixels
            end
            emit("    x="..elem.x..", y="..elem.y..", w="..emitW..", h="..emitH..",")
            emit("    text=\""..(elem.text or "").."\""..", bg=\""..elem.bg.."\", fg=\""..elem.fg.."\",")
            emit("    visible="..(elem.visible and "true" or "false")..",")
            if spPixels then
                local pW=#spPixels[1]; local pH=#spPixels
                emit("    spriteRef={width="..pW..",height="..pH..",")
                emit("      pixels={")
                for sy=1,pH do
                    local rowStr="        {"
                    for sx=1,pW do
                        rowStr=rowStr..tostring(spPixels[sy][sx] or colors.black)
                        if sx<pW then rowStr=rowStr.."," end
                    end
                    rowStr=rowStr.."},"
                    emit(rowStr)
                end
                emit("      }")
                emit("    },")
            end
            emit("  })")

            if elem.script and elem.script ~= "" then
                local compiled = compileCosmicScript(elem.script, elem.name, allElems, allSceneNames)
                emit("  do")
                for _,cl in ipairs({compiled:match("([^\n]*)\n?") and compiled or ""}) do end
                local clines = {}
                local cs = compiled.."\n"
                for cl in cs:gmatch("([^\n]*)\n") do table.insert(clines, cl) end
                for _,cl in ipairs(clines) do
                    emit("    "..cl)
                end
                emit("    "..vname..".handlers = _handlers")
                emit("  end")
            end

            emit("  table.insert(_scene.elements, "..vname..")")
            emit("")
        end
        emit("end")
    end

    emit("")
    emit("-- ============================================================")
    emit("--  ENTRY POINT")
    emit("-- ============================================================")
    local firstScene = proj.scenes[1] and proj.scenes[1].name or "main"
    emit("_CE_ChangeScene(\""..firstScene.."\")")
    emit("_CE_MainLoop()")

    local f = fs.open(filePath, "w")
    f.write(table.concat(out, "\n"))
    f.close()
end

local PANEL_W    = 22
local MENUBAR_H  = 2
local STATUSBAR_H= 1
local CANVAS_X   = 1
local function canvasTop() return ed.hideMenu and 1 or (MENUBAR_H + 1) end
local function canvasH()   return H - (ed.hideMenu and 0 or MENUBAR_H) - (ed.hideStatus and 0 or STATUSBAR_H) end
local CANVAS_W_FN= function() return ed.propertiesOpen and (W-PANEL_W) or W end

local menu = {
    open     = nil,
    fileOpts = { "New Project", "Open Project", "Save", "Export .lua", "---", "Quit" },
    addOpts  = { "Button", "Label", "InputBox", "Sprite" },
    sceneOpts= {},
}

local function drawMenubar()
    if ed.hideMenu then return end
    fillRect(1,1,W,1,C.panelDark)
    local title = " \4 CosmicEngine v"..CE_VERSION.."  \149  "..project.name..(project.modified and " *" or "")
    writeAt(2,1,title,C.accent,C.panelDark)
    local runBtn = " Run "
    writeAt(W-#runBtn,1,runBtn,C.bg,C.success)

    fillRect(1,2,W,1,C.panel)
    local tabs = {
        { label="  File  ",  key="file"  },
        { label="  Add   ",  key="add"   },
        { label="  Scene ",  key="scene" },
        { label="  Help  ",  key="help"  },
    }
    local tx = 1
    for _,t in ipairs(tabs) do
        local isOpen = menu.open == t.key
        local fg = isOpen and C.bg    or C.text
        local bg = isOpen and C.accent or C.panel
        writeAt(tx, 2, t.label, fg, bg)
        tx = tx + #t.label
    end
    local isProps = ed.propertiesOpen
    writeAt(W-7, 2, " Props ", isProps and C.bg or C.text, isProps and C.accent or C.accentDim)

    if menu.open == "file" then
        local opts = menu.fileOpts
        local dw = 18
        for i,opt in ipairs(opts) do
            local bg2 = C.panelDark
            local fg2 = opt=="---" and C.panel or C.text
            fillRect(1, 2+i, dw, 1, bg2)
            if opt ~= "---" then
                writeAt(2, 2+i, pad(opt, dw-2), fg2, bg2)
            else
                writeAt(2, 2+i, string.rep("\140",dw-2), C.panel, bg2)
            end
        end
    elseif menu.open == "add" then
        local opts = menu.addOpts
        local dw = 14
        for i,opt in ipairs(opts) do
            fillRect(10, 2+i, dw, 1, C.panelDark)
            writeAt(11, 2+i, pad(opt, dw-2), C.text, C.panelDark)
        end
    elseif menu.open == "scene" then
        menu.sceneOpts = {}
        for _,sc2 in ipairs(project.scenes) do
            table.insert(menu.sceneOpts, sc2.name)
        end
        table.insert(menu.sceneOpts, "---")
        table.insert(menu.sceneOpts, "+ New Scene")
        table.insert(menu.sceneOpts, "---")
        table.insert(menu.sceneOpts, "+ Background")
        table.insert(menu.sceneOpts, "+ Clear Background")
        local dw = 18
        for i,opt in ipairs(menu.sceneOpts) do
            local isCur = (project.scenes[project.currentScene] and
                           project.scenes[project.currentScene].name == opt)
            local fg2 = opt=="---" and C.panel or (isCur and C.accent or C.text)
            local bg2 = C.panelDark
            fillRect(20, 2+i, dw, 1, bg2)
            if opt ~= "---" then
                local prefix = isCur and "\16 " or "  "
                writeAt(21, 2+i, pad(prefix..opt, dw-2), fg2, bg2)
            else
                writeAt(21, 2+i, string.rep("\140",dw-2), C.panel, bg2)
            end
        end
    end
end

local function drawCanvas()
    local cw=CANVAS_W_FN()
    local ch=canvasH()
    fillRect(CANVAS_X, canvasTop(), cw, ch, C.canvas)

    for y=canvasTop(),canvasTop()+ch-1 do
        for x=CANVAS_X,CANVAS_X+cw-1,4 do
            writeAt(x,y,"\7",C.accentDim,C.canvas)
        end
    end

    local sc=currentScene()
    if sc and sc.bgImage then
        local img=loadPaintImage(sc.bgImage)
        if img then
            for y=1,#img do
                local row=img[y]
                local ay=canvasTop()+y-1
                if ay>=canvasTop() and ay<=canvasTop()+ch-1 then
                    for x=1,#row do
                        local col=row[x]
                        local ax=CANVAS_X+x-1
                        if col and col>0 and ax>=CANVAS_X and ax<=CANVAS_X+cw-1 then
                            term.setCursorPos(ax,ay)
                            term.setBackgroundColor(col)
                            term.write(" ")
                        end
                    end
                end
            end
        end
    end
    if sc then
        for i,elem in ipairs(sc.elements) do
            local isSelected=(ed.selectedElem==i)
            local bg=C[elem.bg] or colors[elem.bg] or C.panel
            local fg=C[elem.fg] or colors[elem.fg] or C.text

            if elem.type=="Button" then
                local label=" "..elem.text.." "
                label=pad(label,elem.w)
                local drawBg = isSelected and C.success or bg
                writeAt(elem.x,elem.y,label,fg,drawBg)
            elseif elem.type=="Label" then
                local drawBg = isSelected and C.accentDim or bg
                writeAt(elem.x,elem.y,pad(elem.text,elem.w),fg,drawBg)
            elseif elem.type=="InputBox" then
                local drawBg = isSelected and C.accentDim or (colors[elem.bg] or C.panel)
                writeAt(elem.x,elem.y,"["..pad(elem.text,elem.w-2).."]",fg,drawBg)
            elseif elem.type=="Sprite" then
                local px=elem.pixels
                if px and #px>0 and #px[1]>0 then
                    local pW=#px[1]; local pH=#px
                    for sy=1,math.min(pH,ch-(elem.y-canvasTop())) do
                        for sx=1,math.min(pW,cw-(elem.x-CANVAS_X)) do
                            local col=px[sy][sx] or colors.black
                            local dy=elem.y+sy-1
                            local dx=elem.x+sx-1
                            if dx>=CANVAS_X and dx<=CANVAS_X+cw-1
                            and dy>=canvasTop() and dy<=canvasTop()+ch-1 then
                                term.setCursorPos(dx,dy)
                                term.setBackgroundColor(col)
                                term.write(" ")
                            end
                        end
                    end
                else
                    writeAt(elem.x,elem.y,pad("[Sprite?]",elem.w),C.dim,C.panel)
                end
                if isSelected then
                    writeAt(elem.x,elem.y,"\4",C.success,colors.black)
                end
            end

            if isSelected then
                writeAt(elem.x-1>=CANVAS_X and elem.x-1 or elem.x,
                        elem.y, "\16", C.success, C.canvas)
            end
        end
    end
end

local function drawProperties()
    if not ed.propertiesOpen then return end
    local px = W - PANEL_W + 1
    local ch = canvasH()

    fillRect(px, canvasTop(), PANEL_W, ch, C.panelDark)

    fillRect(px, canvasTop(), PANEL_W, 1, C.accentDim)
    writeAt(px+1, canvasTop(), pad("Properties", PANEL_W-4), C.text, C.accentDim)
    writeAt(W-1,  canvasTop(), "X", C.bg, C.danger)

    local sc = currentScene()
    if not sc or not ed.selectedElem or not sc.elements[ed.selectedElem] then
        writeAt(px+1, canvasTop()+2, "No element", C.dim, C.panelDark)
        writeAt(px+1, canvasTop()+3, "selected.", C.dim, C.panelDark)
        return
    end

    local elem = sc.elements[ed.selectedElem]
    local row  = canvasTop() + 1

    local function divider()
        writeAt(px, row, string.rep("\140", PANEL_W), C.panel, C.panelDark)
        row = row + 1
    end
    local function prop(label, val, col)
        if row > canvasTop() + ch - 1 then return end
        writeAt(px+1, row, pad(label, 8), C.dim, C.panelDark)
        writeAt(px+9, row, pad(tostring(val), PANEL_W-10), col or C.text, C.panelDark)
        row = row + 1
    end
    local function btn(label, bg, fg)
        if row > canvasTop() + ch - 1 then return end
        fillRect(px, row, PANEL_W, 1, bg or C.accentDim)
        writeAt(px+1, row, centre(label, PANEL_W-2), fg or C.bg, bg or C.accentDim)
        row = row + 1
    end

    prop("Type",   elem.type,   C.accent)
    prop("Name",   elem.name,   C.warn)
    prop("Pos",    elem.x..","..elem.y)
    prop("Size",   elem.w.."x"..elem.h)
    if elem.type ~= "Sprite" then
        prop("Text", elem.text,  C.warn)
        prop("BG",   elem.bg)
        prop("FG",   elem.fg)
    else
        local pdim = elem.pixels and #elem.pixels.."x"..#elem.pixels[1] or "none"
        prop("Art", pdim, C.purple)
    end

    divider()

    btn("Edit Script",  C.accentDim)
    if elem.type == "Sprite" then
        btn("Edit Sprite", C.purple)
    end
    btn("Rename",       C.orange)
    btn("Resize",       C.accentDim)
    btn("Move",         C.accentDim)
    divider()
    btn("Delete",       C.danger)
end

local function drawStatusBar()
    if ed.hideStatus then return end
    fillRect(1,H,W,1,C.panelDark)
    local sc=currentScene()
    local scName=sc and sc.name or "none"
    local elemCount=sc and #sc.elements or 0
    local sceneCount=#project.scenes
    local info="Scene: "..scName.." ["..project.currentScene.."/"..sceneCount.."]  |  "..elemCount.." element(s)"
    if ed.selectedElem and sc and sc.elements[ed.selectedElem] then
        local e=sc.elements[ed.selectedElem]
        info=info.."  |  Selected: "..e.name.." ("..e.type..")"
    end
    writeAt(2,H,info,C.dim,C.panelDark)
    if ed.msg then
        local fg=ed.msg.kind=="ok" and C.success or ed.msg.kind=="err" and C.danger or C.warn
        writeAt(W-#ed.msg.text-3,H,ed.msg.text,fg,C.panelDark)
    end
end

local function drawEdgeArrows()
    writeAt(W-8, 1, " "..(ed.hideMenu and "\25" or "\24").." ", C.accent, ed.hideMenu and C.canvas or C.panelDark)
    writeAt(W-3, H, " "..(ed.hideStatus and "\24" or "\25").." ", C.accent, ed.hideStatus and C.canvas or C.panelDark)
end

local function redrawEditor()
    cls()
    drawCanvas()
    drawProperties()
    drawMenubar()
    drawStatusBar()
    drawEdgeArrows()
end

local function promptAt(label,y,default)
    fillRect(1,y,W,1,C.panelDark)
    writeAt(2,y,label..": ",C.accent,C.panelDark)
    local x=#label+4
    fillRect(x,y,W-x-1,1,C.panel)
    term.setCursorPos(x,y); term.setBackgroundColor(C.panel)
    term.setTextColor(C.text); term.setCursorBlink(true)
    local r=read(nil,nil,nil,default)
    term.setCursorBlink(false); term.setBackgroundColor(C.bg)
    return r
end

local function propertiesPanelHit(cx,cy)
    if not ed.propertiesOpen then return nil end
    local px = W - PANEL_W + 1
    if cx < px then return nil end

    if cy == canvasTop() and cx == W-1 then return "close_props" end

    local sc = currentScene()
    if not sc or not ed.selectedElem then return nil end
    local elem = sc.elements[ed.selectedElem]
    if not elem then return nil end

    local row = canvasTop() + 1
    local propCount = 4
    if elem.type ~= "Sprite" then propCount = propCount + 3
    else propCount = propCount + 1 end
    local divRow1 = canvasTop() + 1 + propCount

    local btnRow = divRow1 + 1
    local btnNames = {"Edit Script"}
    if elem.type == "Sprite" then table.insert(btnNames, "Edit Sprite") end
    table.insert(btnNames, "Rename")
    table.insert(btnNames, "Resize")
    table.insert(btnNames, "Move")
    local divRow2 = btnRow + #btnNames
    local delRow  = divRow2 + 1

    for i,name in ipairs(btnNames) do
        if cy == btnRow + i - 1 then return name end
    end
    if cy == delRow then return "Delete" end
    return nil
end

local function completePool(line, cx)
    local prefix = line:sub(1, cx-1)
    local base, sep, tok = prefix:match("^(.*)([:%.])([%w_]*)$")
    local pool
    if sep then
        local objWord = base:match("([%w_]+)$")
        if objWord == "Engine" then pool = COMP_ENGINE_CALLS
        elseif objWord == "SceneManager" then pool = COMP_SCENE_CALLS
        else pool = COMP_ELEM_METHODS end
    else
        tok = prefix:match("([%w_]*)$")
        pool = {}
        for _,w in ipairs(COMP_KEYWORDS) do table.insert(pool, w) end
        for _,sc in ipairs(project.scenes) do
            for _,el in ipairs(sc.elements) do table.insert(pool, el.name) end
        end
        table.insert(pool, "Engine"); table.insert(pool, "SceneManager"); table.insert(pool, "self")
    end
    local tokStart = #prefix - #(tok or "") + 1
    local lower = tok:lower()
    local cands = {}
    for _,w in ipairs(pool) do
        if w:lower():sub(1, #lower) == lower then table.insert(cands, w) end
    end
    table.sort(cands)
    return cands, tokStart, sep
end

local function editElementScript(elem)
    ed.scriptElem=elem
    ed.scriptLines={}
    local s=(elem.script or "").."\n"
    for line in s:gmatch("([^\n]*)\n") do
        table.insert(ed.scriptLines,line)
    end
    if #ed.scriptLines==0 then ed.scriptLines={""} end
    ed.scriptCursorX=1; ed.scriptCursorY=1; ed.scriptScroll=0
    ed.tabList=nil

    local ED_LN_W=4
    local CONTENT_Y=3
    local held={}

    while true do
        cls()
        fillRect(1,1,W,1,C.panelDark)
        writeAt(2,1,"CosmicScript Editor  \149  "..elem.name,C.accent,C.panelDark)
        writeAt(W-20,1,"[Ctrl+S Save] [Ctrl+Q]",C.dim,C.panelDark)
        fillRect(1,2,W,1,C.panelDark)
        writeAt(2,2,"Events: OnClick{ }  OnSceneLoad{ }  OnTick{ }  OnKeyPress(k){ }  OnValueChange{ }",C.dim,C.panelDark)

        local cH=H-3
        for row=1,cH do
            local li=ed.scriptScroll+row
            local y=CONTENT_Y+row-1
            fillRect(1,y,ED_LN_W,1,C.panel)
            writeAt(1,y,rpad(tostring(li),ED_LN_W-1).." ",C.dim,C.panel)
            fillRect(ED_LN_W+1,y,W-ED_LN_W,1,C.edBg)
            if li<=#ed.scriptLines then
                writeAt(ED_LN_W+1,y,pad(ed.scriptLines[li],W-ED_LN_W-1),C.edFg,C.edBg)
            end
        end

        fillRect(1,H,W,1,C.panelDark)
        writeAt(2,H,"Ln "..ed.scriptCursorY.." Col "..ed.scriptCursorX.."  |  CosmicScript",C.dim,C.panelDark)
        writeAt(W-19,H,"Tab: autocomplete",C.dim,C.panelDark)

        local scrY=CONTENT_Y+(ed.scriptCursorY-ed.scriptScroll)-1
        if scrY>=CONTENT_Y and scrY<=H-1 then
            term.setCursorPos(ED_LN_W+ed.scriptCursorX,scrY)
            term.setCursorBlink(true)
        end

        local ev={os.pullEvent()}
        if ev[1]=="key" then
            local k=ev[2]; held[k]=true
            local ctrl=held[keys.leftCtrl] or held[keys.rightCtrl]

            if ctrl and k==keys.q then
                break
            elseif ctrl and k==keys.s then
                elem.script=table.concat(ed.scriptLines,"\n")
                project.modified=true
                setMsg("Script saved.","ok")
                break
            elseif k==keys.up then
                if ed.scriptCursorY>1 then
                    ed.scriptCursorY=ed.scriptCursorY-1
                    ed.scriptCursorX=math.min(ed.scriptCursorX,#(ed.scriptLines[ed.scriptCursorY] or "")+1)
                    if ed.scriptCursorY<=ed.scriptScroll then ed.scriptScroll=math.max(0,ed.scriptCursorY-1) end
                end
            elseif k==keys.down then
                if ed.scriptCursorY<#ed.scriptLines then
                    ed.scriptCursorY=ed.scriptCursorY+1
                    ed.scriptCursorX=math.min(ed.scriptCursorX,#(ed.scriptLines[ed.scriptCursorY] or "")+1)
                    if ed.scriptCursorY>ed.scriptScroll+cH then ed.scriptScroll=ed.scriptCursorY-cH end
                end
            elseif k==keys.left then
                if ed.scriptCursorX>1 then ed.scriptCursorX=ed.scriptCursorX-1
                elseif ed.scriptCursorY>1 then
                    ed.scriptCursorY=ed.scriptCursorY-1
                    ed.scriptCursorX=#(ed.scriptLines[ed.scriptCursorY] or "")+1
                end
            elseif k==keys.right then
                local ll=#(ed.scriptLines[ed.scriptCursorY] or "")
                if ed.scriptCursorX<=ll then ed.scriptCursorX=ed.scriptCursorX+1
                elseif ed.scriptCursorY<#ed.scriptLines then
                    ed.scriptCursorY=ed.scriptCursorY+1; ed.scriptCursorX=1
                end
            elseif k==keys.home then ed.scriptCursorX=1
            elseif k==keys["end"] then
                ed.scriptCursorX=#(ed.scriptLines[ed.scriptCursorY] or "")+1
            elseif k==keys.enter then
                local line=ed.scriptLines[ed.scriptCursorY] or ""
                local before=line:sub(1,ed.scriptCursorX-1)
                local after=line:sub(ed.scriptCursorX)
                ed.scriptLines[ed.scriptCursorY]=before
                table.insert(ed.scriptLines,ed.scriptCursorY+1,after)
                ed.scriptCursorY=ed.scriptCursorY+1; ed.scriptCursorX=1
                if ed.scriptCursorY>ed.scriptScroll+cH then ed.scriptScroll=ed.scriptCursorY-cH end
            elseif k==keys.backspace then
                if ed.scriptCursorX>1 then
                    local line=ed.scriptLines[ed.scriptCursorY] or ""
                    ed.scriptLines[ed.scriptCursorY]=line:sub(1,ed.scriptCursorX-2)..line:sub(ed.scriptCursorX)
                    ed.scriptCursorX=ed.scriptCursorX-1
                elseif ed.scriptCursorY>1 then
                    local above=ed.scriptLines[ed.scriptCursorY-1] or ""
                    local curr=ed.scriptLines[ed.scriptCursorY] or ""
                    ed.scriptCursorX=#above+1
                    ed.scriptLines[ed.scriptCursorY-1]=above..curr
                    table.remove(ed.scriptLines,ed.scriptCursorY)
                    ed.scriptCursorY=ed.scriptCursorY-1
                end
            elseif k==keys.tab then
                local line=ed.scriptLines[ed.scriptCursorY] or ""
                local cands, tokStart, isMember = completePool(line, ed.scriptCursorX)
                if #cands == 0 or (not isMember and tokStart > ed.scriptCursorX-1) then
                    ed.scriptLines[ed.scriptCursorY]=line:sub(1,ed.scriptCursorX-1).."  "..line:sub(ed.scriptCursorX)
                    ed.scriptCursorX=ed.scriptCursorX+2
                    ed.tabList=nil
                else
                    local word=line:sub(tokStart, ed.scriptCursorX-1)
                    local list=ed.tabList
                    local isMember2=false
                    if list then
                        for _,w in ipairs(list) do
                            if w==word then isMember2=true; break end
                        end
                    end
                    if not isMember2 then list=cands end
                    ed.tabList=list
                    local idx=1
                    for i,w in ipairs(list) do
                        if w==word then idx = i<#list and i+1 or 1; break end
                    end
                    local comp=list[idx]
                    ed.scriptLines[ed.scriptCursorY]=line:sub(1,tokStart-1)..comp..line:sub(ed.scriptCursorX)
                    ed.scriptCursorX=tokStart+#comp
                end
            elseif k==keys.delete then
                local line=ed.scriptLines[ed.scriptCursorY] or ""
                if ed.scriptCursorX<=#line then
                    ed.scriptLines[ed.scriptCursorY]=line:sub(1,ed.scriptCursorX-1)..line:sub(ed.scriptCursorX+1)
                elseif ed.scriptCursorY<#ed.scriptLines then
                    ed.scriptLines[ed.scriptCursorY]=line..(ed.scriptLines[ed.scriptCursorY+1] or "")
                    table.remove(ed.scriptLines,ed.scriptCursorY+1)
                end
            end
        elseif ev[1]=="key_up" then
            held[ev[2]]=false
        elseif ev[1]=="char" then
            local ch=ev[2]
            local ctrl=held[keys.leftCtrl] or held[keys.rightCtrl]
            if not ctrl then
                local line=ed.scriptLines[ed.scriptCursorY] or ""
                ed.scriptLines[ed.scriptCursorY]=line:sub(1,ed.scriptCursorX-1)..ch..line:sub(ed.scriptCursorX)
                ed.scriptCursorX=ed.scriptCursorX+1
            end
        elseif ev[1]=="term_resize" then
            W,H=term.getSize()
        end
    end
    term.setCursorBlink(false)
end

local function editSprite(elem)
    local px = elem.pixels
    if not px or #px==0 then return end
    local pW = #px[1]
    local pH = #px
    local artName = elem.name

    local PALETTE_Y=3
    local CANVAS_SX=10
    local CANVAS_SY=2
    local ZOOM=2

    local curColor=1
    local curX=1; local curY=1

    while true do
        cls()
        fillRect(1,1,W,1,C.panelDark)
        writeAt(2,1,"Sprite Editor  \149  "..artName.." ("..pW.."x"..pH..")",C.accent,C.panelDark)
        writeAt(W-7,1,"[Q] Done",C.dim,C.panelDark)

        writeAt(1,2,"Palette:",C.accent,C.panelDark)
        for i,col in ipairs(COLOR_IDS) do
            local py=PALETTE_Y+i-1
            if py<=H-1 then
                local sel=curColor==i
                term.setCursorPos(1,py)
                term.setBackgroundColor(col)
                term.write(sel and ">>" or "  ")
                writeAt(3,py,pad(COLOR_NAMES[i],7),C.text,C.panelDark)
            end
        end

        for sy=1,pH do
            for sx=1,pW do
                local px2=CANVAS_SX+(sx-1)*ZOOM
                local py=CANVAS_SY+sy-1
                if px2<=W and py<=H-1 then
                    term.setCursorPos(px2,py)
                    term.setBackgroundColor(px[sy][sx] or colors.black)
                    local isCur=(sx==curX and sy==curY)
                    term.write(isCur and "[]" or "  ")
                end
            end
        end

        writeAt(1,PALETTE_Y+16,"Current:",C.dim,C.panelDark)
        term.setCursorPos(1,PALETTE_Y+17)
        term.setBackgroundColor(COLOR_IDS[curColor])
        term.write("        ")

        writeAt(1,H,"Arrows=move  Enter=paint  C=clear  S=fill",C.dim,C.panelDark)

        local ev={os.pullEvent()}
        if ev[1]=="key" then
            local k=ev[2]
            if k==keys.q then break
            elseif k==keys.up    then curY=math.max(1,curY-1)
            elseif k==keys.down  then curY=math.min(pH,curY+1)
            elseif k==keys.left  then curX=math.max(1,curX-1)
            elseif k==keys.right then curX=math.min(pW,curX+1)
            elseif k==keys.enter or k==keys.space then
                px[curY][curX]=COLOR_IDS[curColor]
                project.modified=true
            elseif k==keys.c then
                for y=1,pH do for x=1,pW do px[y][x]=colors.black end end
                project.modified=true
            elseif k==keys.s then
                for y=1,pH do for x=1,pW do
                    px[y][x]=COLOR_IDS[curColor]
                end end
                project.modified=true
            elseif k==keys.tab then
                curColor=curColor%#COLOR_IDS+1
            end
        elseif ev[1]=="mouse_click" then
            local btn,cx,cy=ev[2],ev[3],ev[4]
            if cx>=1 and cx<=9 then
                local pi=cy-PALETTE_Y+1
                if pi>=1 and pi<=#COLOR_IDS then curColor=pi end
            end
            local sx=math.floor((cx-CANVAS_SX)/ZOOM)+1
            local sy=cy-CANVAS_SY+1
            if sx>=1 and sx<=pW and sy>=1 and sy<=pH then
                if btn==1 then
                    px[sy][sx]=COLOR_IDS[curColor]
                    project.modified=true
                elseif btn==2 then
                    px[sy][sx]=colors.black
                    project.modified=true
                end
            end
        elseif ev[1]=="term_resize" then W,H=term.getSize() end
    end
end

local function saveProject(path)
    local f=fs.open(path,"w")
    f.write(textutils.serialiseJSON(project))
    f.close()
    project.modified=false
    setMsg("Saved: "..path,"ok")
end

local function loadProjectFile(path)
    if not fs.exists(path) then return false end
    local f=fs.open(path,"r")
    local raw=f.readAll(); f.close()
    local ok,data=pcall(textutils.unserialiseJSON,raw)
    if ok and data then
        project=data; project.modified=false
        for _,sc in ipairs(project.scenes or {}) do
            for _,elem in ipairs(sc.elements or {}) do
                if elem.type=="Sprite" and not elem.pixels
                and elem.spriteIdx and project.sprites
                and project.sprites[elem.spriteIdx] then
                    elem.pixels=project.sprites[elem.spriteIdx].pixels
                end
            end
        end
        project.sprites=nil
        return true
    end
    return false
end

local function runProject()
    local tmp="/cosmicengine_temp_run.lua"
    local ok,err=pcall(exportProject,project,tmp)
    if not ok then
        setMsg("Export error: "..tostring(err),"err"); return
    end
    cls()
    local fn,loadErr=loadfile(tmp)
    if not fn then
        cls(); writeAt(1,1,"Run error: "..tostring(loadErr),C.danger,C.bg)
        writeAt(1,3,"Press any key.",C.dim,C.bg); os.pullEvent("key")
    else
        local rok,rerr=pcall(fn)
        if not rok then
            cls(); writeAt(1,1,"Runtime error:",C.danger,C.bg)
            local row=2
            for line in (tostring(rerr).."\n"):gmatch("([^\n]*)\n") do
                writeAt(1,row,line,C.warn,C.bg); row=row+1
            end
            writeAt(1,row+1,"Press any key.",C.dim,C.bg); os.pullEvent("key")
        end
    end
    if fs.exists(tmp) then fs.delete(tmp) end
end

local function menubarHit(cx,cy)
    if cy == 1 and cx >= W-8 and cx <= W-6 then return "toggle_menu" end
    if cy == H and cx >= W-3 and cx <= W-1 then return "toggle_status" end
    if ed.hideMenu then return nil end
    if cy == 1 then
        if cx >= W-5 then return "run" end
    end

    if cy == 2 then
        if cx >= 1  and cx <= 8  then
            menu.open = menu.open=="file"  and nil or "file";  return "menu_toggle"
        end
        if cx >= 9  and cx <= 16 then
            menu.open = menu.open=="add"   and nil or "add";   return "menu_toggle"
        end
        if cx >= 17 and cx <= 24 then
            menu.open = menu.open=="scene" and nil or "scene"; return "menu_toggle"
        end
        if cx >= 25 and cx <= 32 then
            return "help"
        end
        if cx >= W-7 and cx <= W-1 then
            return "props"
        end
    end

    if menu.open == "file" and cy >= 3 and cy <= 2+#menu.fileOpts and cx >= 1 and cx <= 18 then
        local opt = menu.fileOpts[cy-2]
        if opt and opt ~= "---" then
            menu.open = nil
            if opt == "New Project"  then return "new_project" end
            if opt == "Open Project" then return "open_project" end
            if opt == "Save"         then return "save" end
            if opt == "Export .lua"  then return "export" end
            if opt == "Quit"         then return "quit" end
        end
        return "menu_toggle"
    end

    if menu.open == "add" and cy >= 3 and cy <= 2+#menu.addOpts and cx >= 10 and cx <= 24 then
        local opt = menu.addOpts[cy-2]
        if opt then
            menu.open = nil
            return "add_"..opt
        end
        return "menu_toggle"
    end

    if menu.open == "scene" and cy >= 3 and cy <= 2+#menu.sceneOpts and cx >= 20 and cx <= 38 then
        local opt = menu.sceneOpts[cy-2]
        if opt and opt ~= "---" then
            menu.open = nil
            if opt == "+ New Scene" then return "add_scene" end
            if opt == "+ Background" then return "scene_bg" end
            if opt == "+ Clear Background" then return "scene_bg_clear" end
            for i,sc2 in ipairs(project.scenes) do
                if sc2.name == opt then
                    project.currentScene = i
                    ed.selectedElem = nil
                    return "menu_toggle"
                end
            end
        end
        return "menu_toggle"
    end

    return nil
end

local function showHelp()
    local doc = {}
    local function h(s) table.insert(doc, s) end
    h("COSMICENGINE v"..CE_VERSION)
    h("")
    h("--- EDITOR KEYS ---")
    h("Q  deselect / close properties")
    h("Delete  delete selected element")
    h("Drag mouse  move element")
    h("")
    h("--- SCRIPT EDITOR ---")
    h("Ctrl+S save   Ctrl+Q close")
    h("Arrows move cursor   Home/End line")
    h("Tab  autocomplete elements, methods,")
    h("     keywords, Engine & SceneManager")
    h("")
    h("--- SPRITE EDITOR ---")
    h("Arrows move   Enter/Space paint")
    h("C clear all   S fill all   Tab next color")
    h("Left-click paint   Right-click erase")
    h("")
    h("--- EVENTS ---")
    h("OnClick{ }")
    h("OnSceneLoad{ }")
    h("OnTick{ }          (self, dt)")
    h("OnKeyPress(k){ }")
    h("OnValueChange{ }   (self, newValue)")
    h("")
    h("--- STATEMENTS ---")
    h("var x = value            local variable")
    h("if(cond){ } elseif(cond){ } else{ }")
    h("while(cond){ }")
    h("!= means not equal")
    h("")
    h("--- ELEMENT METHODS ---")
    h("self:SetText(t)      self:GetText()")
    h("self:SetValue(v)     self:GetValue()")
    h("self:SetBg(c)        self:SetFg(c)")
    h("self:SetVisible(b)   self:SetPosition(x,y)")
    h("")
    h("--- ENGINE ---")
    h("Engine:Print(msg)")
    h("Engine:Wait(sec)")
    h("Engine:PlayNote(instrument, pitch)")
    h("Engine:Quit()")
    h("")
    h("--- SCENE MANAGER ---")
    h("SceneManager:ChangeScene(name)")
    h("SceneManager:GetCurrentScene()")
    h("")
    h("--- COLORS ---")
    h("white orange magenta lightBlue yellow")
    h("lime pink gray lightGray cyan purple")
    h("blue brown green red black")
    h("")
    h("--- SCENES ---")
    h("Scene > Background sets a .nfp file")
    h("painted in the Paint program as the")
    h("background, drawn behind all elements.")
    h("")
    h("--- UPDATES ---")
    h("Checks cosmitech.co.uk for a new version")
    h("and updates itself on every launch.")

    local scroll = 0
    while true do
        cls()
        fillRect(1,1,W,1,C.panelDark)
        writeAt(2,1," \4 CosmicEngine Help  [Q] close  [Up/Down] scroll",C.accent,C.panelDark)
        local pageH = H-2
        for i=1,pageH do
            local di = scroll+i
            if di <= #doc then
                local line = doc[di]
                local fg = line:sub(1,3)=="---" and C.warn or
                          (line:match("^[A-Z0-9]") and C.accent or C.dim)
                writeAt(1, 1+i, pad(line, W), fg, C.bg)
            else
                fillRect(1,1+i,W,1,C.bg)
            end
        end
        local ev={os.pullEvent()}
        if ev[1]=="key" then
            local k=ev[2]
            if k==keys.q then return end
            if k==keys.up then scroll=math.max(0,scroll-1) end
            if k==keys.down and scroll+pageH<#doc then scroll=scroll+1 end
        end
    end
end

local function runStart()
    while true do
        cls()
        fillRect(1,1,W,H,C.bg)
        fillRect(1,1,W,1,C.panelDark)
        writeAt(2,1," \4 CosmicEngine v"..CE_VERSION,C.accent,C.panelDark)
        local mid=math.floor(H/2)
        writeAt(math.floor((W-14)/2)+1,mid-3,"COSMIC ENGINE",C.accent,C.bg)
        writeAt(math.floor((W-26)/2)+1,mid-2,"The CC:Tweaked Game Engine",C.dim,C.bg)
        writeAt(1,mid,string.rep("\140",W),C.panel,C.bg)
        writeAt(math.floor((W-16)/2)+1,mid+1,"[N] New Project",C.text,C.bg)
        writeAt(math.floor((W-16)/2)+1,mid+2,"[O] Open Project",C.text,C.bg)

        local ev={os.pullEvent()}
        if ev[1]=="key" then
            local k=ev[2]
            if k==keys.n then
                cls()
                writeAt(2,3,"New Project",C.accent,C.bg)
                writeAt(1,4,string.rep("\140",W),C.panel,C.bg)
                local name=promptAt("Project name",6,"MyGame")
                if name=="" then name="MyGame" end
                project={name=name,scenes={newScene("main")},currentScene=1,modified=false}
                ed.screen="editor"
                setMsg("New project: "..name,"ok")
                return
            elseif k==keys.o then
                cls()
                writeAt(2,3,"Open Project",C.accent,C.bg)
                local path=promptAt("Project file (.cep)",6,"")
                if path~="" then
                    if loadProjectFile(path) then
                        ed.screen="editor"
                        setMsg("Loaded: "..path,"ok")
                        return
                    else
                        writeAt(2,8,"File not found or invalid.",C.danger,C.bg)
                        writeAt(2,10,"Press any key.",C.dim,C.bg)
                        os.pullEvent("key")
                    end
                end
            end
        elseif ev[1]=="mouse_click" then
            local btn,cx,cy=ev[2],ev[3],ev[4]
            local mid2=math.floor(H/2)
            if cy==mid2+1 then ed.screen="editor"
                project={name="MyGame",scenes={newScene("main")},currentScene=1,modified=false}
                return
            end
        end
    end
end

local function runEditor()
    ed.selectedElem=nil; ed.propertiesOpen=false

    while ed.screen=="editor" do
        redrawEditor()

        if ed.msg and ed.msgTimer>0 then
            ed.msgTimer=ed.msgTimer-1
            if ed.msgTimer==0 then ed.msg=nil end
        end

        local ev={os.pullEvent()}

        if ev[1]=="key" then
            local k=ev[2]; ed.held[k]=true
            if k==keys.delete and ed.selectedElem then
                local sc=currentScene()
                if sc then
                    table.remove(sc.elements,ed.selectedElem)
                    ed.selectedElem=nil; project.modified=true
                end
            elseif k==keys.q then
                ed.selectedElem=nil; ed.propertiesOpen=false
            end

        elseif ev[1]=="key_up" then
            ed.held[ev[2]]=false

        elseif ev[1]=="mouse_click" then
            local btn,cx,cy=ev[2],ev[3],ev[4]

            local th=menubarHit(cx,cy)
            if not th and menu.open then menu.open=nil end
            if th then
                if th=="run" or th=="menu_toggle" then
                    if th=="run" then runProject() end
                elseif th=="toggle_menu" then
                    ed.hideMenu = not ed.hideMenu
                    if ed.hideMenu then menu.open=nil end
                elseif th=="toggle_status" then
                    ed.hideStatus = not ed.hideStatus
                elseif th=="props" then
                    ed.propertiesOpen = not ed.propertiesOpen
                elseif th=="help" then
                    showHelp()
                elseif th=="new_project" then
                    cls()
                    writeAt(2,3,"New Project",C.accent,C.bg)
                    local name=promptAt("Project name",5,"MyGame")
                    if name=="" then name="MyGame" end
                    project={name=name,scenes={newScene("main")},currentScene=1,modified=false}
                    ed.selectedElem=nil; ed.propertiesOpen=false
                    setMsg("New project: "..name,"ok")
                elseif th=="open_project" then
                    cls()
                    writeAt(2,3,"Open Project",C.accent,C.bg)
                    local path=promptAt("Project file (.cep)",5,"")
                    if path~="" then
                        if loadProjectFile(path) then setMsg("Loaded: "..path,"ok")
                        else setMsg("File not found or invalid.","err") end
                    end
                elseif th=="export" then
                    cls()
                    writeAt(2,3,"Export Project",C.accent,C.bg)
                    local path=promptAt("Export to (.lua)",5,project.name..".lua")
                    if path~="" then
                        local ok2,err2=pcall(exportProject,project,path)
                        if ok2 then setMsg("Exported: "..path,"ok")
                        else setMsg("Export failed: "..tostring(err2),"err") end
                    end
                elseif th=="save" then
                    cls()
                    writeAt(2,3,"Save Project",C.accent,C.bg)
                    local path=promptAt("Save to (.cep)",5,project.name..".cep")
                    if path~="" then saveProject(path) end
                elseif th=="quit" then
                    cls()
                    writeAt(2,3,"Quit CosmicEngine",C.warn,C.bg)
                    writeAt(2,5,"Unsaved changes will be lost. [y/n]",C.dim,C.bg)
                    if project.modified then
                        term.setCursorBlink(true)
                        while true do
                            local _,k2=os.pullEvent("key")
                            if k2==keys.y then term.setCursorBlink(false); ed.screen="quit"; return end
                            if k2==keys.n or k2==keys.backspace then term.setCursorBlink(false); break end
                        end
                    else
                        ed.screen="quit"; return
                    end
                elseif th=="add_scene" then
                    local sname=promptAt("Scene name",H-2,"Scene"..#project.scenes+1)
                    if sname~="" then
                        table.insert(project.scenes,newScene(sname))
                        project.currentScene=#project.scenes
                        project.modified=true
                        setMsg("Added scene: "..sname,"ok")
                    end
                elseif th=="scene_bg" then
                    local sc=currentScene()
                    if sc then
                        cls()
                        writeAt(2,3,"Scene Background",C.accent,C.bg)
                        writeAt(2,4,"A .nfp file made with the Paint program.",C.dim,C.bg)
                        local path=promptAt("Paint file (.nfp)",5,sc.bgImage or "")
                        if path~="" then
                            if fs.exists(path) then
                                sc.bgImage=path; paintCache[path]=nil; project.modified=true
                                setMsg("Background: "..path,"ok")
                            else
                                setMsg("File not found: "..path,"err")
                            end
                        end
                    end
                elseif th=="scene_bg_clear" then
                    local sc=currentScene()
                    if sc and sc.bgImage then
                        sc.bgImage=nil; project.modified=true
                        setMsg("Background cleared","ok")
                    end
                elseif th=="next_scene" then
                    project.currentScene=project.currentScene%#project.scenes+1
                    ed.selectedElem=nil
                elseif th:match("^add_") then
                    local elemType=th:sub(5)
                    local sc=currentScene()
                    if sc then
                        local e=newElement(elemType,CANVAS_X+5,canvasTop()+2)
                        e.name=elemType..#sc.elements+1
                        table.insert(sc.elements,e)
                        ed.selectedElem=#sc.elements
                        ed.propertiesOpen=true
                        project.modified=true
                        setMsg("Added "..elemType,"ok")
                    end
                end
            end

            local pa=not th and propertiesPanelHit(cx,cy)
            if pa then
                local sc=currentScene()
                local elem=sc and ed.selectedElem and sc.elements[ed.selectedElem]
                if pa=="close_props" then
                    ed.propertiesOpen=false
                elseif pa=="Edit Script" and elem then
                    editElementScript(elem)
                elseif pa=="Edit Sprite" and elem then
                    if elem.type=="Sprite" and elem.pixels then
                        editSprite(elem)
                    else
                        setMsg("Not a sprite element","warn")
                    end
                elseif pa=="Rename" and elem then
                    local newName=promptAt("New name",H-2,elem.name)
                    if newName~="" then elem.name=newName; project.modified=true end
                elseif pa=="Resize" and elem then
                    local wStr=promptAt("Width",H-2,tostring(elem.w))
                    local hStr=promptAt("Height",H-3,tostring(elem.h))
                    elem.w=tonumber(wStr) or elem.w
                    elem.h=tonumber(hStr) or elem.h
                    project.modified=true
                elseif pa=="Move" and elem then
                    local xStr=promptAt("X",H-2,tostring(elem.x))
                    local yStr=promptAt("Y",H-3,tostring(elem.y))
                    elem.x=tonumber(xStr) or elem.x
                    elem.y=tonumber(yStr) or elem.y
                    project.modified=true
                elseif pa=="Delete" and elem then
                    table.remove(sc.elements,ed.selectedElem)
                    ed.selectedElem=nil; ed.propertiesOpen=false
                    project.modified=true
                end
            end

            if not th and cy>=canvasTop() and cy<=canvasTop()+canvasH()-1 then
                local cw=CANVAS_W_FN()
                if cx>=CANVAS_X and cx<=CANVAS_X+cw-1 then
                    local sc=currentScene()
                    local hit=nil
                    if sc then
                        for i=#sc.elements,1,-1 do
                            local e=sc.elements[i]
                            if cx>=e.x and cx<e.x+e.w
                            and cy>=e.y and cy<e.y+e.h then
                                hit=i; break
                            end
                        end
                    end
                    if hit then
                        ed.selectedElem=hit
                        ed.propertiesOpen=true
                    else
                        ed.selectedElem=nil
                        ed.propertiesOpen=false
                    end
                end
            end

        elseif ev[1]=="mouse_drag" then
            local btn,cx,cy=ev[2],ev[3],ev[4]
            if ed.selectedElem and btn==1 then
                local sc=currentScene()
                local elem=sc and sc.elements[ed.selectedElem]
                if elem then
                    elem.x=math.max(CANVAS_X,math.min(cx,CANVAS_W_FN()-elem.w+1))
                    local top=canvasTop()
                    local bot=top+canvasH()-1
                    elem.y=math.max(top,math.min(cy,bot-elem.h+1))
                    if elem.y<=top+1 then ed.hideMenu=true end
                    if elem.y+elem.h-1>=bot-1 then ed.hideStatus=true end
                    if elem.y>top+2 and elem.y+elem.h-1<bot-2 then
                        ed.hideMenu=false; ed.hideStatus=false
                    end
                    project.modified=true
                end
            end

        elseif ev[1]=="term_resize" then
            W,H=term.getSize()
        end
    end
end

local UPDATE_URL = "https://cosmitech.co.uk/public/downloads/CosmicEngine.lua"
local UPDATE_TMP = "/cosmicengine_update.lua"

local function verParts(v)
    local a,b,c = v:match("(%d+)%.?(%d*)%.?(%d*)")
    return tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0
end
local function verNewer(v1,v2)
    local a1,b1,c1 = verParts(v1)
    local a2,b2,c2 = verParts(v2)
    if a1~=a2 then return a1>a2 end
    if b1~=b2 then return b1>b2 end
    return c1>c2
end

local function checkForUpdates()
    if not shell or not fs or not fs.exists then return end
    cls()
    writeAt(2,2,"Checking for updates...",C.dim,C.bg)
    local ok = shell.run("wget", UPDATE_URL, UPDATE_TMP)
    cls()
    if not ok or not fs.exists(UPDATE_TMP) then
        writeAt(2,2,"Could not reach the update server.",C.warn,C.bg)
        sleep(1)
        return
    end
    local f = fs.open(UPDATE_TMP,"r")
    local content = f and f.readAll()
    if f then f.close() end
    local newVer = content and content:match('CE_VERSION%s*=%s*"([^"]+)"') or nil
    if not newVer or not verNewer(newVer, CE_VERSION) then
        fs.delete(UPDATE_TMP)
        writeAt(2,2,"CosmicEngine is up to date.",C.dim,C.bg)
        sleep(1)
        return
    end
    local target = shell.getRunningProgram()
    if not target or target=="" then target="/CosmicEngine.lua" end
    local ok2, err2 = pcall(function()
        local dst = fs.open(target,"w")
        dst.write(content)
        dst.close()
    end)
    fs.delete(UPDATE_TMP)
    if not ok2 then
        writeAt(2,2,"Update failed: "..tostring(err2),C.danger,C.bg)
        sleep(1)
        return
    end
    return true
end

local function main()
    term.setCursorBlink(false)
    if checkForUpdates() then
        cls()
        writeAt(2,2,"CosmicEngine updated. Run it again to play.",C.accent,C.bg)
        return
    end
    while true do
        if ed.screen=="start" then
            runStart()
        elseif ed.screen=="editor" then
            runEditor()
        elseif ed.screen=="quit" then
            cls()
            writeAt(1,1,"CosmicEngine closed. Your game awaits!",C.accent,C.bg)
            term.setCursorPos(1,2)
            return
        else
            ed.screen="start"
        end
    end
end

main()
