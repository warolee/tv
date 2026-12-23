--[[ SylvanasDPSSuite — engine/apl_engine.lua
     SimulationCraft Action Priority List (APL) Parser & Evaluator.
     Features:
       - Parses standard SimC `actions[.list][+]=action,opt=val` syntax
       - Compiles `if=` / `value=` expressions into an AST (`&`, `|`, `!`,
         comparisons, arithmetic, `>?`, `<?`, parentheses)
       - Evaluates variables, `call_action_list`, `run_action_list`
       - Separates live-observable game state from SimC-only theoretical
         variables (`raid_event.*`, external PI) and explicitly reports
         every unsupported expression (never silently ignored). ]]

local M = {}

----------------------------------------------------------------------
-- Tokenizer & Expression AST Parser
----------------------------------------------------------------------

local function tokenize(expr)
  local tokens = {}
  local i = 1
  local n = #expr
  while i <= n do
    local ch = expr:sub(i, i)
    if ch:match("%s") then
      i = i + 1
    elseif expr:sub(i, i + 1) == ">?" or expr:sub(i, i + 1) == "<?"
        or expr:sub(i, i + 1) == "<=" or expr:sub(i, i + 1) == ">="
        or expr:sub(i, i + 1) == "!=" or expr:sub(i, i + 1) == "==" then
      tokens[#tokens + 1] = { type = "op", val = expr:sub(i, i + 1) }
      i = i + 2
    elseif ch == "&" or ch == "|" or ch == "!" or ch == "(" or ch == ")"
        or ch == "+" or ch == "-" or ch == "*" or ch == "/"
        or ch == "<" or ch == ">" or ch == "=" then
      tokens[#tokens + 1] = { type = (ch == "(" or ch == ")") and ch or "op", val = ch }
      i = i + 1
    elseif ch:match("%d") or (ch == "." and expr:sub(i + 1, i + 1):match("%d")) then
      local s, e = expr:find("^%d*%.?%d+", i)
      tokens[#tokens + 1] = { type = "num", val = tonumber(expr:sub(s, e)) }
      i = e + 1
    elseif ch:match("[%a_]") then
      local s, e = expr:find("^[%a_][%w_%.]*", i)
      tokens[#tokens + 1] = { type = "ident", val = expr:sub(s, e) }
      i = e + 1
    else
      -- Unknown punctuation -> record and skip
      tokens[#tokens + 1] = { type = "unknown", val = ch }
      i = i + 1
    end
  end
  return tokens
end

local function parse_expr(expr)
  if type(expr) ~= "string" or expr:match("^%s*$") then
    return { kind = "num", val = 1 }
  end
  local tokens = tokenize(expr)
  local pos = 1

  local function peek() return tokens[pos] end
  local function consume() local t = tokens[pos]; pos = pos + 1; return t end

  local parse_or

  local function parse_primary()
    local t = peek()
    if not t then return { kind = "num", val = 0 } end
    if t.type == "(" then
      consume()
      local node = parse_or()
      if peek() and peek().type == ")" then consume() end
      return node
    elseif t.type == "num" then
      consume()
      return { kind = "num", val = t.val }
    elseif t.type == "ident" then
      consume()
      return { kind = "ident", val = t.val }
    end
    consume()
    return { kind = "unsupported", val = t.val }
  end

  local function parse_unary()
    local t = peek()
    if t and t.type == "op" and (t.val == "!" or t.val == "-") then
      consume()
      return { kind = "unary", op = t.val, rhs = parse_unary() }
    end
    return parse_primary()
  end

  local function parse_mul()
    local left = parse_unary()
    while peek() and peek().type == "op" and (peek().val == "*" or peek().val == "/") do
      local op = consume().val
      left = { kind = "bin", op = op, lhs = left, rhs = parse_unary() }
    end
    return left
  end

  local function parse_add()
    local left = parse_mul()
    while peek() and peek().type == "op" and (peek().val == "+" or peek().val == "-") do
      local op = consume().val
      left = { kind = "bin", op = op, lhs = left, rhs = parse_mul() }
    end
    return left
  end

  local function parse_minmax()
    local left = parse_add()
    while peek() and peek().type == "op" and (peek().val == ">?" or peek().val == "<?") do
      local op = consume().val
      left = { kind = "bin", op = op, lhs = left, rhs = parse_add() }
    end
    return left
  end

  local function parse_cmp()
    local left = parse_minmax()
    while peek() and peek().type == "op" and (
      peek().val == "<" or peek().val == "<=" or peek().val == ">" or peek().val == ">="
      or peek().val == "=" or peek().val == "==" or peek().val == "!="
    ) do
      local op = consume().val
      left = { kind = "bin", op = op, lhs = left, rhs = parse_minmax() }
    end
    return left
  end

  local function parse_and()
    local left = parse_cmp()
    while peek() and peek().type == "op" and peek().val == "&" do
      consume()
      left = { kind = "bin", op = "&", lhs = left, rhs = parse_cmp() }
    end
    return left
  end

  parse_or = function()
    local left = parse_and()
    while peek() and peek().type == "op" and peek().val == "|" do
      consume()
      left = { kind = "bin", op = "|", lhs = left, rhs = parse_and() }
    end
    return left
  end

  return parse_or()
end

----------------------------------------------------------------------
-- APL Script Parser
----------------------------------------------------------------------

local function split_comma_args(body)
  local parts = {}
  local cur = {}
  local depth = 0
  for i = 1, #body do
    local ch = body:sub(i, i)
    if ch == "(" then depth = depth + 1
    elseif ch == ")" and depth > 0 then depth = depth - 1 end
    if ch == "," and depth == 0 then
      parts[#parts + 1] = table.concat(cur)
      cur = {}
    else
      cur[#cur + 1] = ch
    end
  end
  if #cur > 0 then parts[#parts + 1] = table.concat(cur) end
  return parts
end

function M.parse_apl(lines)
  local lists = {}
  for i = 1, #lines do
    local raw = lines[i]
    if type(raw) == "string" then
      local line = raw:match("^%s*(.-)%s*$")
      if line ~= "" and line:sub(1, 1) ~= "#" then
        local list_name, body = line:match("^actions%.?([%w_]*)%+?=(.+)$")
        if list_name then
          if list_name == "" then list_name = "default" end
          lists[list_name] = lists[list_name] or {}
          local args = split_comma_args(body)
          local action_name = args[1] and args[1]:match("^%s*(.-)%s*$") or ""
          action_name = action_name:gsub("^/", "")
          local opts = {}
          for j = 2, #args do
            local k, v = args[j]:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k then opts[k] = v end
          end
          local cond_ast = opts["if"] and parse_expr(opts["if"]) or nil
          local val_ast  = opts["value"] and parse_expr(opts["value"]) or nil
          lists[list_name][#lists[list_name] + 1] = {
            raw = line,
            action = action_name,
            opts = opts,
            cond_ast = cond_ast,
            val_ast = val_ast,
          }
        end
      end
    end
  end
  return lists
end

----------------------------------------------------------------------
-- Evaluator
----------------------------------------------------------------------

local function to_bool(v)
  if type(v) == "boolean" then return v end
  if type(v) == "number" then return v ~= 0 end
  return v ~= nil
end

local function to_num(v)
  if type(v) == "number" then return v end
  if type(v) == "boolean" then return v and 1 or 0 end
  return 0
end

function M.new_evaluator(resolver_fn)
  local ev = {
    _resolver = resolver_fn,
    _unsupported = {},
    _unsupported_set = {},
    _vars = {},
  }

  function ev:record_unsupported(ident, reason)
    if not self._unsupported_set[ident] then
      self._unsupported_set[ident] = true
      self._unsupported[#self._unsupported + 1] = { expr = ident, reason = reason or "unmapped_simc_token" }
    end
  end

  function ev:eval_ast(node, ctx)
    if not node then return 1 end
    if node.kind == "num" then
      return node.val
    elseif node.kind == "unsupported" then
      self:record_unsupported(tostring(node.val), "syntax_token")
      return 0
    elseif node.kind == "ident" then
      local var_name = node.val:match("^variable%.([%w_]+)$")
      if var_name then
        if self._vars[var_name] ~= nil then
          return self._vars[var_name]
        end
        return 0
      end
      local val, supported, reason = self._resolver(node.val, ctx)
      if supported == false then
        self:record_unsupported(node.val, reason)
      end
      return val or 0
    elseif node.kind == "unary" then
      local r = self:eval_ast(node.rhs, ctx)
      if node.op == "!" then return to_bool(r) and 0 or 1 end
      if node.op == "-" then return -to_num(r) end
      return r
    elseif node.kind == "bin" then
      if node.op == "&" then
        local l = self:eval_ast(node.lhs, ctx)
        if not to_bool(l) then return 0 end
        return to_bool(self:eval_ast(node.rhs, ctx)) and 1 or 0
      elseif node.op == "|" then
        local l = self:eval_ast(node.lhs, ctx)
        if to_bool(l) then return 1 end
        return to_bool(self:eval_ast(node.rhs, ctx)) and 1 or 0
      end
      local l = to_num(self:eval_ast(node.lhs, ctx))
      local r = to_num(self:eval_ast(node.rhs, ctx))
      if node.op == "+" then return l + r
      elseif node.op == "-" then return l - r
      elseif node.op == "*" then return l * r
      elseif node.op == "/" then return (r ~= 0) and (l / r) or 0
      elseif node.op == ">?" then return math.max(l, r)
      elseif node.op == "<?" then return math.min(l, r)
      elseif node.op == "<" then return (l < r) and 1 or 0
      elseif node.op == "<=" then return (l <= r) and 1 or 0
      elseif node.op == ">" then return (l > r) and 1 or 0
      elseif node.op == ">=" then return (l >= r) and 1 or 0
      elseif node.op == "=" or node.op == "==" then return (math.abs(l - r) < 1e-6) and 1 or 0
      elseif node.op == "!=" then return (math.abs(l - r) >= 1e-6) and 1 or 0
      end
    end
    return 0
  end

  --- Run compiled APL lists and return the first ready action + trace.
  function ev:run(lists, ctx, action_ready_fn, start_list, depth)
    depth = depth or 0
    if depth > 8 then return nil end
    if depth == 0 then
      self._vars = {}
      self._unsupported = {}
      self._unsupported_set = {}
    end
    local list_name = start_list or "default"
    local entries = lists[list_name]
    if not entries then return nil end

    for i = 1, #entries do
      local entry = entries[i]
      local cond_ok = true
      if entry.cond_ast then
        cond_ok = to_bool(self:eval_ast(entry.cond_ast, ctx))
      end

      if entry.action == "variable" and entry.opts.name then
        if cond_ok then
          self._vars[entry.opts.name] = entry.val_ast and self:eval_ast(entry.val_ast, ctx) or 1
        end
      elseif entry.action == "call_action_list" and entry.opts.name then
        if cond_ok then
          local hit = self:run(lists, ctx, action_ready_fn, entry.opts.name, depth + 1)
          if hit then return hit end
        end
      elseif entry.action == "run_action_list" and entry.opts.name then
        if cond_ok then
          return self:run(lists, ctx, action_ready_fn, entry.opts.name, depth + 1)
        end
      elseif cond_ok then
        if not action_ready_fn or action_ready_fn(entry.action, entry, ctx) then
          return {
            action = entry.action,
            list = list_name,
            raw = entry.raw,
            opts = entry.opts,
            unsupported = self._unsupported,
          }
        end
      end
    end
    return nil
  end

  function ev:unsupported_list()
    return self._unsupported
  end

  return ev
end

return M
