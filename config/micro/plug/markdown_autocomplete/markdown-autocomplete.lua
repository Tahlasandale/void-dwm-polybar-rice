-- Markdown Autocomplete Plugin for Micro Editor
-- Provides intelligent autocompletion for Markdown syntax (UTF-8 rune-safe)

VERSION = "1.2.0"

local micro = import("micro")
local buffer = import("micro/buffer")
local config = import("micro/config")

local pluginName = "markdown_autocomplete"

local defaultOptions = {
    enableFormatting = true,
    enableCodeBlocks = true,
    enableChecklists = true,
    enableAutoPairs = true,
    enableLists = true,
    enableListCleanup = true,
    showMessages = false,
}

local validOptions = {}
for key in pairs(defaultOptions) do
    validOptions[key] = true
end

local function log(message)
    micro.Log(string.format("[%s] %s", pluginName, message))
end

local function qualifiedOption(name)
    return string.format("%s.%s", pluginName, name)
end

local function getOption(name)
    local ok, value = pcall(config.GetGlobalOption, qualifiedOption(name))
    if ok and value ~= nil then
        return value
    end
    return defaultOptions[name]
end

local function setOption(name, value)
    if not validOptions[name] then
        return false, string.format("Unknown option '%s'", name)
    end
    local ok, err = pcall(config.SetGlobalOptionNative, qualifiedOption(name), value)
    if not ok then
        return false, err
    end
    return true
end

local function toggleOption(name)
    local newValue = not getOption(name)
    local ok, err = setOption(name, newValue)
    if not ok then
        return nil, err
    end
    return newValue
end

local function notify(message)
    if getOption("showMessages") then
        micro.InfoBar():Message(message)
    end
    log(message)
end

local function cursorLoc(bp)
    return -bp.Cursor.Loc
end

-- UTF-8 rune helpers (Micro's cursor.X is 0-based in runes, while Lua string.sub uses bytes)
local function utf8Chars(s)
    local chars = {}
    local i = 1
    local len = #s
    while i <= len do
        local b = string.byte(s, i)
        local step = 1
        if b < 0x80 then
            step = 1
        elseif b < 0xE0 then
            step = 2
        elseif b < 0xF0 then
            step = 3
        else
            step = 4
        end
        chars[#chars + 1] = string.sub(s, i, i + step - 1)
        i = i + step
    end
    return chars
end

-- 1-based inclusive rune slice
local function runeSub(chars, startIdx, endIdx)
    local n = #chars
    if startIdx < 1 then startIdx = 1 end
    if endIdx > n then endIdx = n end
    if startIdx > endIdx then return "" end
    return table.concat(chars, "", startIdx, endIdx)
end

local function countOccurrences(str, needle)
    if needle == "" then return 0 end
    local count = 0
    local pos = 1
    while true do
        local found = string.find(str, needle, pos, true)
        if not found then break end
        count = count + 1
        pos = found + #needle
    end
    return count
end

-- Order matters: longer triggers first.
-- Bare "[" is intentionally NOT here so Obsidian [[wikilinks]], [0], and [^1]
-- work cleanly via autoPairs ("[" -> "[]").
local patterns = {
    { trigger = "**", insert = "****", description = "Bold text", cursorOffset = 2, skipIfNext = "**", parityCheck = true, option = "enableFormatting" },
    { trigger = "~~", insert = "~~~~", description = "Strikethrough", cursorOffset = 2, skipIfNext = "~~", parityCheck = true, option = "enableFormatting" },
    { trigger = "$", insert = "$$", description = "Inline math", cursorOffset = 1, skipIfNext = "$", parityCheck = true, option = "enableFormatting" },
    { trigger = "![", insert = "![]()", description = "Image", cursorOffset = 3, option = "enableFormatting" },
    { trigger = "`", insert = "``", description = "Inline code", cursorOffset = 1, skipIfNext = "`", onlyInlineContext = true, option = "enableFormatting" },
    { trigger = "- [", insert = "- [ ] ", description = "Checklist", cursorOffset = 0, requireLineStart = true, option = "enableChecklists" },
    { trigger = "* [", insert = "* [ ] ", description = "Checklist", cursorOffset = 0, requireLineStart = true, option = "enableChecklists" },
    { trigger = "+ [", insert = "+ [ ] ", description = "Checklist", cursorOffset = 0, requireLineStart = true, option = "enableChecklists" },
}

local typstPatterns = {
    { trigger = "**", insert = "**", description = "Bold text", cursorOffset = 1, skipIfNext = "*", parityCheck = true, option = "enableFormatting" },
    { trigger = "__", insert = "__", description = "Italic text", cursorOffset = 1, skipIfNext = "_", parityCheck = true, option = "enableFormatting" },
    { trigger = "$", insert = "$$", description = "Math formula", cursorOffset = 1, skipIfNext = "$", parityCheck = true, option = "enableFormatting" },
    { trigger = "`", insert = "``", description = "Inline code", cursorOffset = 1, skipIfNext = "`", onlyInlineContext = true, option = "enableFormatting" }
}

local fencePattern = { insert = "```\n\n```", description = "Code block", cursorOffset = 4, option = "enableCodeBlocks" }

local autoPairs = {
    { open = "(", close = ")" },
    { open = "{", close = "}" },
    { open = "[", close = "]" },
    { open = "\"", close = "\"" }
}

local function isMarkdownFile(bp)
    local ft = bp.Buf:FileType()
    if ft == "markdown" or ft == "md" then
        return true
    end
    local name = bp.Buf:GetName()
    if name and (name:match("%.md$") or name:match("%.markdown$")) then
        return true
    end
    return false
end

local function isTypstFile(bp)
    local ft = bp.Buf:FileType()
    if ft == "typst" then
        return true
    end
    local name = bp.Buf:GetName()
    if name and name:match("%.typ$") then
        return true
    end
    return false
end

local function isListSupportedFile(bp)
    return isMarkdownFile(bp) or isTypstFile(bp)
end

-- Returns false to expand the snippet, true to ignore the trigger (keep typed text),
-- or "close" when the closing delimiter already exists right after the cursor
-- (typed duplicate is deleted and cursor steps over the existing delimiter).
local function shouldSkipCompletion(chars, column, pattern, triggerLen)
    if pattern.skipIfNext then
        local skipLen = #pattern.skipIfNext
        local ahead = runeSub(chars, column + 1, column + skipLen)
        if ahead == pattern.skipIfNext then
            return "close"
        end
    end

    local beforeTrigger = runeSub(chars, 1, column - triggerLen)

    if pattern.parityCheck then
        -- Count how many times this symmetric delimiter appeared earlier on the line.
        -- Even count (0, 2, 4...) => opening a new pair (expand).
        -- Odd count (1, 3, 5...)  => closing an already-open pair (do not expand).
        local count = countOccurrences(beforeTrigger, pattern.trigger)
        if (count % 2) == 1 then
            return true
        end
    end

    if pattern.requireLineStart then
        if beforeTrigger ~= "" and beforeTrigger:match("%S") then
            return true
        end
    end

    if pattern.onlyInlineContext then
        if beforeTrigger:match("^%s*`*$") then
            return true
        end
        local prevChar = runeSub(chars, column - triggerLen, column - triggerLen)
        if prevChar:match("[%w]") or (#prevChar > 1) then
            return true
        end
        local count = countOccurrences(beforeTrigger, "`")
        if (count % 2) == 1 then
            return true
        end
    end

    return false
end

local function backtickRun(chars, column)
    local run = 0
    for i = column, 1, -1 do
        if chars[i] ~= "`" then
            break
        end
        run = run + 1
    end
    return run
end

local function detectPattern(bp)
    local activePatterns = nil
    if isMarkdownFile(bp) then
        activePatterns = patterns
    elseif isTypstFile(bp) then
        activePatterns = typstPatterns
    else
        return nil
    end

    local cursor = bp.Cursor
    local column = cursor.X
    if column == 0 then
        return nil
    end

    local chars = utf8Chars(bp.Buf:Line(cursor.Y))

    if getOption("enableCodeBlocks") then
        local run = backtickRun(chars, column)
        if run >= 3 then
            local beforeRun = runeSub(chars, 1, column - run)
            if beforeRun:match("^%s*$") then
                return fencePattern, run
            end
        end
    end

    -- Typing a second "$" inside "$|$" at the start of a line upgrades to a display math block "$$\n\n$$"
    if isMarkdownFile(bp) and getOption("enableFormatting") then
        if column >= 2 and chars[column] == "$" and chars[column - 1] == "$" and chars[column + 1] == "$" then
            local beforeDollars = runeSub(chars, 1, column - 2)
            if beforeDollars:match("^%s*$") then
                return { insert = "$$\n\n$$", cursorOffset = 3, deleteRight = 1 }, 2
            end
        end
    end

    for _, pattern in ipairs(activePatterns) do
        if not pattern.option or getOption(pattern.option) then
            local triggerLen = #pattern.trigger
            if column >= triggerLen then
                local startPos = column - triggerLen + 1
                local snippet = runeSub(chars, startPos, column)
                if snippet == pattern.trigger then
                    local skip = shouldSkipCompletion(chars, column, pattern, triggerLen)
                    if skip == "close" then
                        return pattern, triggerLen, "close"
                    end
                    if not skip then
                        return pattern, triggerLen
                    end
                end
            end
        end
    end
    return nil
end

local function insertCompletion(bp, pattern, triggerLen)
    for _ = 1, triggerLen do
        bp:Backspace()
    end
    for _ = 1, (pattern.deleteRight or 0) do
        bp:Delete()
    end
    bp.Buf:Insert(cursorLoc(bp), pattern.insert)
    local offset = pattern.cursorOffset or 0
    for _ = 1, offset do
        bp.Cursor:Left()
    end
end

-- Remove the duplicate closing delimiter just typed and step cursor past the existing one.
local function closeTrigger(bp, triggerLen, skipLen)
    for _ = 1, triggerLen do
        bp:Backspace()
    end
    for _ = 1, (skipLen or triggerLen) do
        bp.Cursor:Right()
    end
end

local function isWordChar(ch)
    if not ch or ch == "" then return false end
    return ch:match("%w") ~= nil or #ch > 1
end

local function handleAutoPair(bp, rune)
    if not getOption("enableAutoPairs") then
        return
    end
    local char = rune
    if type(char) == "number" then
        char = string.char(char)
    end
    if type(char) ~= "string" or char == "" then
        return
    end

    local cursor = bp.Cursor
    local chars = utf8Chars(bp.Buf:Line(cursor.Y))
    local nextChar = chars[cursor.X + 1] or ""
    local prevChar = chars[cursor.X - 1] or ""

    for _, pair in ipairs(autoPairs) do
        if pair.open == pair.close then
            -- Symmetric pair (e.g. '"')
            if char == pair.open then
                if nextChar == pair.close then
                    bp:Backspace()
                    cursor:Right()
                    return
                end
                if isWordChar(prevChar) or prevChar == pair.open or isWordChar(nextChar) then
                    return
                end
                bp.Buf:Insert(cursorLoc(bp), pair.close)
                cursor:Left()
                return
            end
        else
            -- Asymmetric pair: (), {}, []
            if char == pair.close then
                if nextChar == pair.close then
                    bp:Backspace()
                    cursor:Right()
                    return
                end
                return
            end
            if char == pair.open then
                if isWordChar(nextChar) then
                    return
                end
                bp.Buf:Insert(cursorLoc(bp), pair.close)
                cursor:Left()
                return
            end
        end
    end
end

local function clearLine(bp, lineIndex)
    local text = bp.Buf:Line(lineIndex)
    if not text or text == "" then
        return
    end
    local runeLen = #utf8Chars(text)
    bp.Buf:Replace(buffer.Loc(0, lineIndex), buffer.Loc(runeLen, lineIndex), "")
end

local function prefixForAutoIndent(bp, lineIndex, indent)
    local currLine = bp.Buf:Line(lineIndex) or ""
    -- Micro's autoindent already copies leading whitespace onto the new line.
    if currLine:sub(1, #indent) == indent then
        return ""
    end
    return indent
end

local function continueChecklist(bp, prevLine, lineIndex)
    local indent, marker = prevLine:match("^(%s*)([-*+])%s+%[[ xX]%]%s+")
    if not marker then
        return false
    end
    local prefix = prefixForAutoIndent(bp, lineIndex, indent)
    bp.Buf:Insert(cursorLoc(bp), string.format("%s%s [ ] ", prefix, marker))
    return true
end

local function continueNumberedList(bp, prevLine, lineIndex)
    local indent, digits = prevLine:match("^(%s*)(%d+)%.%s+")
    if not digits then
        return false
    end
    local nextNum = tonumber(digits) + 1
    local prefix = prefixForAutoIndent(bp, lineIndex, indent)
    bp.Buf:Insert(cursorLoc(bp), string.format("%s%d. ", prefix, nextNum))
    return true
end

local function continueBulletList(bp, prevLine, lineIndex)
    local indent, marker = prevLine:match("^(%s*)([-*+])%s+")
    if not marker then
        return false
    end
    local prefix = prefixForAutoIndent(bp, lineIndex, indent)
    bp.Buf:Insert(cursorLoc(bp), string.format("%s%s ", prefix, marker))
    return true
end

local function isEmptyListItem(line)
    return line:match("^%s*[-*+]%s+%[[ xX]?%]%s*$") ~= nil
        or line:match("^%s*[-*+]%s*$") ~= nil
        or line:match("^%s*%d+%.%s*$") ~= nil
end

local function handleListContinuation(bp)
    if not getOption("enableLists") then
        return
    end
    local cursor = bp.Cursor
    local lineIndex = cursor.Y
    if lineIndex <= 0 then
        return
    end
    local prevLine = bp.Buf:Line(lineIndex - 1)
    if not prevLine then
        return
    end
    if isEmptyListItem(prevLine) then
        if getOption("enableListCleanup") then
            clearLine(bp, lineIndex - 1)
            local currLine = bp.Buf:Line(lineIndex) or ""
            if currLine:match("^%s+$") then
                clearLine(bp, lineIndex)
                bp.Cursor.X = 0
            end
        end
        return
    end
    if getOption("enableChecklists") and continueChecklist(bp, prevLine, lineIndex) then
        return
    end
    if continueNumberedList(bp, prevLine, lineIndex) then
        return
    end
    continueBulletList(bp, prevLine, lineIndex)
end

local function parseBoolean(value)
    local lowered = string.lower(value)
    if lowered == "true" or lowered == "1" or lowered == "on" or lowered == "yes" then
        return true
    elseif lowered == "false" or lowered == "0" or lowered == "off" or lowered == "no" then
        return false
    end
    return nil
end

local function toggleMessagesCommand(bp, args)
    local newValue, err = toggleOption("showMessages")
    if newValue == nil then
        micro.InfoBar():Error(err or "Unable to toggle messages")
        return
    end
    local status = newValue and "enabled" or "disabled"
    micro.InfoBar():Message(string.format("Markdown autocomplete messages %s", status))
end

local function setOptionCommand(bp, args)
    if not args or #args < 2 then
        micro.InfoBar():Error("Usage: markdown-autocomplete-set <option> <true|false>")
        return
    end
    local option = args[1]
    local rawValue = args[2]
    if not validOptions[option] then
        micro.InfoBar():Error(string.format("Unknown option '%s'", option))
        return
    end
    local parsed = parseBoolean(rawValue)
    if parsed == nil then
        micro.InfoBar():Error("Value must be true/false, on/off, yes/no, or 1/0")
        return
    end
    local ok, err = setOption(option, parsed)
    if not ok then
        micro.InfoBar():Error(err or "Could not update option")
        return
    end
    micro.InfoBar():Message(string.format("%s=%s", option, tostring(parsed)))
end

local function statusCommand(bp, args)
    local parts = {}
    for key in pairs(defaultOptions) do
        parts[#parts + 1] = string.format("%s=%s", key, tostring(getOption(key)))
    end
    table.sort(parts)
    micro.InfoBar():Message(table.concat(parts, ", "))
end

-- When typing "]" inside an image/link snippet ("![alt|]()" or "[text|]()"),
-- remove the duplicate "]" and jump past "](" so the cursor lands inside "()".
local function handleSnippetCloser(bp, rune)
    if not getOption("enableFormatting") then
        return false
    end
    local char = rune
    if type(char) == "number" then
        char = string.char(char)
    end
    if char ~= "]" then
        return false
    end
    local cursor = bp.Cursor
    local chars = utf8Chars(bp.Buf:Line(cursor.Y))
    local ahead1 = chars[cursor.X + 1] or ""
    local ahead2 = chars[cursor.X + 2] or ""
    if ahead1 == "]" and ahead2 == "(" then
        bp:Backspace()
        cursor:Right()
        cursor:Right()
        return true
    end
    return false
end

function onRune(bp, rune)
    if not isMarkdownFile(bp) and not isTypstFile(bp) then
        return true
    end

    local pattern, triggerLen, action = detectPattern(bp)
    if pattern then
        if action == "close" then
            closeTrigger(bp, triggerLen, pattern.skipIfNext and #pattern.skipIfNext or triggerLen)
        else
            insertCompletion(bp, pattern, triggerLen)
        end
        return true
    end
    if isMarkdownFile(bp) and handleSnippetCloser(bp, rune) then
        return true
    end
    handleAutoPair(bp, rune)
    return true
end

function onInsertNewline(bp)
    if not isListSupportedFile(bp) then
        return true
    end
    handleListContinuation(bp)
    return true
end

function init()
    for key, value in pairs(defaultOptions) do
        config.RegisterCommonOption(pluginName, key, value)
    end
    notify("init() called")
    config.MakeCommand("markdown-autocomplete-toggle", toggleMessagesCommand, config.NoComplete)
    config.MakeCommand("markdown-autocomplete-set", setOptionCommand, config.NoComplete)
    config.MakeCommand("markdown-autocomplete-status", statusCommand, config.NoComplete)
    config.AddRuntimeFile(pluginName, config.RTHelp, "help/markdown-autocomplete.md")
end
