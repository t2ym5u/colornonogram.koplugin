local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local ScreenBase                = require("screen_base")
local BoardZoom                 = require("board_zoom")
local MenuHelper                = require("menu_helper")
local GenProgress               = require("gen_progress")
local ColorNonogramBoard        = lrequire("board")
local ColorNonogramBoardWidget  = lrequire("board_widget")

local DeviceScreen = Device.screen

local GAME_RULES_EN = _([[
Colour Nonogram — Rules

Fill cells with colours to match the clues for each row and column.

Rules:
• Each clue shows a number and a colour — that many consecutive cells must be filled with that colour in that row or column.
• Multiple clues mean multiple runs, in order from top/left to bottom/right.
• Runs of the same colour must have at least one empty cell between them.
• Runs of different colours may be directly adjacent (no gap needed).

Tap a cell to cycle it through the colours and back to empty.
]])

local GAME_RULES_FR = [[
Nonogramme Couleur — Règles

Colorez les cases pour correspondre aux indices de chaque ligne et colonne.

Règles :
• Chaque indice indique un nombre et une couleur — autant de cases consécutives de cette couleur doivent être remplies dans cette ligne ou colonne.
• Plusieurs indices signifient plusieurs séquences, dans l'ordre de haut en bas ou de gauche à droite.
• Deux séquences de couleurs différentes peuvent être directement adjacentes (sans case vide entre elles).
• Deux séquences de la même couleur doivent avoir au moins une case vide entre elles.

Appuyez sur une case pour lui faire parcourir les couleurs, puis revenir à vide.
]]

local ColorNonogramScreen = ScreenBase:extend{}

function ColorNonogramScreen:init()
    local state = self.plugin:loadState()
    local n     = self.plugin:getSetting("grid_n", ColorNonogramBoard.DEFAULT_N)
    local diff  = self.plugin:getSetting("difficulty", "medium")
    self.board  = ColorNonogramBoard:new{ n = n, difficulty = diff, empty = true }
    if not self.board:load(state) then
        GenProgress.run(function(on_progress) self.board:generate(diff, on_progress) end)
    end
    ScreenBase.init(self)
end

function ColorNonogramScreen:serializeState()
    return self.board:serialize()
end

function ColorNonogramScreen:buildLayout()
    local is_landscape = self:isLandscape()

    local title_bar = self:buildTitleBar(_("Color Nonogram"), function()
        return {
            { text = _("New game"),            callback = function() self:onNewGame() end },
            self:makeDailyButtonConfig(),
            { text = self:getSizeButtonText(), callback = function() self:openSizeMenu() end },
            { text = self:getDiffButtonText(), callback = function() self:openDifficultyMenu() end },
            { text = _("Show solution"),       callback = function() self:onReveal() end },
            self:makeRulesButtonConfig(GAME_RULES_EN, GAME_RULES_FR),
        }
    end)

    self.status_text:setMaxWidth(self:getControlsWidth())
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        self:buildActionBar({
            { text = _("Check"), callback = function() self:onCheck() end },
            { text = _("Hint"),  callback = function() self:onHint() end },
            { text = _("Clear"), callback = function() self:onClear() end },
            { text = _("Undo"),  callback = function() self:onUndo() end },
        }),
    }

    -- The widget draws its own thick outer border around clues and grid, so
    -- the frame stays borderless: one visible edge around the board, not two.
    -- Clues make the board wider and taller than the grid alone, so it is
    -- fitted to both budget dimensions rather than to a square.
    local frame_pad   = Size.padding.large
    local frame_extra = 2 * frame_pad
    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    -- The zoomed copy (scale > 1) has larger cells and clue strips as thin
    -- as the board on screen, which stay in view (frozen) while the grid
    -- moves under them.
    local cell1
    local function makeWidget(scale)
        return ColorNonogramBoardWidget:new{
            board        = self.board,
            max_width    = budget_w - frame_extra,
            max_height   = budget_h - frame_extra,
            cell_size    = cell1 and math.floor(cell1 * scale) or nil,
            clue_slot    = cell1,
            onCellTap_cb = function(r, c) self:onCellTap(r, c) end,
        }
    end
    self.board_widget = makeWidget(1)
    cell1 = self.board_widget.cell_w
    -- The clue strips leave the grid cells under 7 mm.
    BoardZoom.attach(self, self.board_widget, {
        cell   = self.board_widget.cell_w,
        build  = makeWidget,
        frozen = function(big) return big.clue_w, big.clue_h end,
        locate = function(big, r, c)
            return big.grid_ox + (c - 1) * big.cell_w, big.grid_oy + (r - 1) * big.cell_h,
                big.cell_w, big.cell_h
        end,
    })
    local board_frame = FrameContainer:new{
        padding    = frame_pad,
        margin     = 0,
        bordersize = 0,
        self.board_widget,
    }

    if is_landscape then
        local content = HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        }
        self:buildLandscapeLayout(title_bar, content)
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

function ColorNonogramScreen:onCellTap(r, c)
    self.board:tapCell(r, c)
    self.board_widget:refresh()
    self.plugin:saveState(self.board:serialize())
    if self.board:isWon() then
        self:updateStatus(_("Congratulations! Puzzle solved!"))
    else
        self:updateStatus()
    end
end

function ColorNonogramScreen:onCheck()
    self.board:check()
    self.board_widget:refresh()
    if self.board:isWon() then
        self:updateStatus(_("Congratulations! Puzzle solved!"))
    else
        self:updateStatus(_("Wrong cells marked."))
    end
end

function ColorNonogramScreen:onClear()
    self.board:clearUser()
    self.board_widget:refresh()
    self.plugin:saveState(self.board:serialize())
    self:updateStatus(_("Board cleared."))
end

function ColorNonogramScreen:onReveal()
    self.board.records_revealed = true -- not a solve (solveRecord)
    self.board:reveal()
    self.board_widget:refresh()
    self.plugin:saveState(self.board:serialize())
    self:updateStatus(_("Solution revealed."))
end

function ColorNonogramScreen:onUndo()
    if self.board:undoMove() then
        self.board_widget:refresh()
        self.plugin:saveState(self.board:serialize())
        self:updateStatus()
    end
end

function ColorNonogramScreen:onNewGame()
    local n    = self.plugin:getSetting("grid_n", ColorNonogramBoard.DEFAULT_N)
    local diff = self.plugin:getSetting("difficulty", "medium")
    self.board  = ColorNonogramBoard:new{ n = n, difficulty = diff, empty = true }
    GenProgress.run(function(on_progress) self.board:generate(diff, on_progress) end)
    self.plugin:saveState(self.board:serialize())
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function ColorNonogramScreen:openSizeMenu()
    local sizes = {}
    for _, sz in ipairs(ColorNonogramBoard.SIZES) do
        sizes[#sizes + 1] = { id = sz, text = sz .. "\xC3\x97" .. sz }
    end
    MenuHelper.openSizeMenu{
        title     = _("Select size"),
        sizes     = sizes,
        current   = self.plugin:getSetting("grid_n", ColorNonogramBoard.DEFAULT_N),
        parent    = self,
        on_select = function(sz)
            if sz ~= self.board.n then
                self.plugin:saveSetting("grid_n", sz)
                self:onNewGame()
            end
        end,
    }
end

function ColorNonogramScreen:openDifficultyMenu()
    MenuHelper.openDifficultyMenu{
        current   = self.plugin:getSetting("difficulty", "medium"),
        parent    = self,
        on_select = function(id)
            self.plugin:saveSetting("difficulty", id)
            if self.diff_button then
                self.diff_button:setText(self:getDiffButtonText(), self.diff_button.width)
            end
            self:onNewGame()
        end,
    }
end

function ColorNonogramScreen:updateStatus(msg)
    local status
    if msg then
        status = msg
    elseif self.board:isWon() then
        status = _("Congratulations! Puzzle solved!")
    else
        local filled = self.board:countFilled()
        local total  = self.board:countSolutionFilled()
        local n      = self.board.n
        local diff   = self.plugin:getSetting("difficulty", "medium")
        local label  = MenuHelper.DIFFICULTY_LABELS[diff] or diff
        status = self:joinStatus(
            T("%1×%1", n),
            label,
            T(_("Filled: %1/%2"), filled, total))
    end
    ScreenBase.updateStatus(self, status)
    -- Every move, hint, undo and reveal ends here, so the bar follows the board.
    self:refreshActionBar()
end

-- Records (game-common's puzzle_stats.lua): nil until the player solves the
-- puzzle. No clock: counts only. A hint keeps it out of the records, and
-- so does "Show solution", which fills the grid (board.records_revealed).
function ColorNonogramScreen:solveRecord()
    local b = self.board
    if not b:isWon() then return nil end
    return { size = T("%1×%1", b.n), level = b.difficulty, assisted = b.records_revealed or nil }
end

-- Show solution copies the solution in, so it ends the round too.
function ColorNonogramScreen:isRoundOver()
    return self.board:isWon()
end

function ColorNonogramScreen:getSizeButtonText()
    local n = self.board.n
    return T(_("Size: %1"), n .. "\xC3\x97" .. n)
end

function ColorNonogramScreen:getDiffButtonText()
    local diff  = self.plugin:getSetting("difficulty", "medium")
    local label = MenuHelper.DIFFICULTY_LABELS[diff] or diff
    return T(_("Difficulty: %1"), label)
end

return ColorNonogramScreen
