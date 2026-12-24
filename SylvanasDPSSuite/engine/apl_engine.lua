--[[ SylvanasDPSSuite — engine/apl_engine.lua
     SimulationCraft Action Priority List (APL) Parser & Evaluator.
     Aligned with simulationcraft/simc (midnight branch) engine/sim/expressions.cpp
     and engine/action/variable.cpp:
       - Operators & precedence: floor()/ceil(), unary (+ - @ !), * % %%, + -,
         <? (max) / >? (min), comparisons (= == != < <= > >= ~= ~!= ~< ~<= ~> ~>=),
         logical & (AND), ^ (XOR), | (OR).
       - Strict expression validation (balanced parens, complete token consumption).
       - Kleene 3-valued taint propagation: unsupported tokens or syntax errors
         never produce true conditions via zero-substitution.
       - Full variable operations: set, add, sub, mul, div, pow, mod, min, max,
         floor, ceil, reset, setif (+ condition/value_else/default), print, report. ]]

local M = {}

----------------------------------------------------------------------
-- Tokenizer & Expression AST Parser
----------------------------------------------------------------------

local THREE_CHAR_OPS = {
  ["~!="] = true, ["~<="] = true, ["~>="] = true,
}

local TWO_CHAR_OPS = {
  [">?"] = true, ["<?"] = true, ["<="] = true, [">="] = true,
  ["!="] = true, ["=="] = true, ["%%"] = true,
  ["~="] = true, ["~<"] = true, ["~>"] = true,
}

local function tokenize(expr)
  local tokens = {}
  local i = 1
  local n = #expr
  while i <= n do
    local ch = expr:sub(i, i)
    if ch:match("%s") then
      i = i + 1
    elseif THREE_CHAR_OPS[expr:sub(i, i + 2)] then
      tokens[#tokens + 1] = { type = "op", val = expr:sub(i, i + 2), pos = i }
      i = i + 3
    elseif TWO_CHAR_OPS[expr:sub(i, i + 1)] then
      tokens[#tokens + 1] = { type = "op", val = expr:sub(i, i + 1), pos = i }
      i = i + 2
    elseif ch == "&" or ch == "|" or ch == "^" or ch == "!" or ch == "@"
        or ch == "(" or ch == ")"
        or ch == "+" or ch == "-" or ch == "*" or ch == "%"
        or ch == "<" or ch == ">" or ch == "=" then
      tokens[#tokens + 1] = { type = (ch == "(" or ch == ")") and ch or "op", val = ch, pos = i }
      i = i + 1
    elseif ch:match("%d") or (ch == "." and expr:sub(i + 1, i + 1):match("%d")) then
      local s, e = expr:find("^%d*%.?%d+", i)
      tokens[#tokens + 1] = { type = "num", val = tonumber(expr:sub(s, e)), pos = i }
      i = e + 1
    elseif ch:match("[%a_]") then
      local s, e = expr:find("^[%a_][%w_%.]*", i)
      tokens[#tokens + 1] = { type = "ident", val = expr:sub(s, e), pos = i }
      i = e + 1
    else
      -- '/' is NOT SimC division (it is action separator) and any other unknown punctuation
      -- is preserved as an explicit unknown token so it fails validation safely.
      tokens[#tokens + 1] = { type = "unknown", val = ch, pos = i }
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
  if #tokens == 0 then
    return { kind = "num", val = 1 }
  end
  local pos = 1
  local parse_errors = {}

  local function peek() return tokens[pos] end
  local function consume() local t = tokens[pos]; pos = pos + 1; return t end
  local function add_err(code)
    parse_errors[#parse_errors + 1] = code
    return { kind = "parse_error", val = code }
  end

  local parse_or

  local function parse_primary()
    local t = peek()
    if not t then
      return add_err("unexpected_eof")
    end
    if t.type == "(" then
      consume()
      if peek() and peek().type == ")" then
        consume()
        return add_err("empty_parens")
      end
      local node = parse_or()
      if not peek() or peek().type ~= ")" then
        return add_err("unclosed_paren")
      end
      consume()
      return node
    elseif t.type == "num" then
      consume()
      return { kind = "num", val = t.val }
    elseif t.type == "ident" then
      consume()
      -- Function calls: floor(x), ceil(x)
      if (t.val == "floor" or t.val == "ceil") and peek() and peek().type == "(" then
        consume()
        if peek() and peek().type == ")" then
          consume()
          return add_err("empty_func_arg:" .. t.val)
        end
        local arg = parse_or()
        if not peek() or peek().type ~= ")" then
          return add_err("unclosed_func_paren:" .. t.val)
        end
        consume()
        return { kind = "func", fn = t.val, arg = arg }
      end
      return { kind = "ident", val = t.val }
    end
    consume()
    return add_err("unexpected_token:" .. tostring(t.val))
  end

  local function parse_unary()
    local t = peek()
    if t and t.type == "op" and (t.val == "!" or t.val == "-" or t.val == "+" or t.val == "@") then
      consume()
      return { kind = "unary", op = t.val, rhs = parse_unary() }
    end
    return parse_primary()
  end

  local function parse_mul()
    local left = parse_unary()
    while peek() and peek().type == "op" and (peek().val == "*" or peek().val == "%" or peek().val == "%%") do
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
      or peek().val == "~=" or peek().val == "~!="
      or peek().val == "~<" or peek().val == "~<="
      or peek().val == "~>" or peek().val == "~>="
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

  local function parse_xor()
    local left = parse_and()
    while peek() and peek().type == "op" and peek().val == "^" do
      consume()
      left = { kind = "bin", op = "^", lhs = left, rhs = parse_and() }
    end
    return left
  end

  parse_or = function()
    local left = parse_xor()
    while peek() and peek().type == "op" and peek().val == "|" do
      consume()
      left = { kind = "bin", op = "|", lhs = left, rhs = parse_xor() }
    end
    return left
  end

  local ast = parse_or()
  if pos <= #tokens then
    local extra = tokens[pos]
    return add_err("trailing_token:" .. tostring(extra.val))
  end
  if #parse_errors > 0 then
    return { kind = "parse_error", val = parse_errors[1] }
  end
  return ast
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

local function parse_target_if(raw)
  local op, expr = raw:match("^%s*([%a_]+)%s*:%s*(.+)%s*$")
  if op == "max" or op == "min" or op == "first" then
    return { op = op, expr_ast = parse_expr(expr), raw = raw }
  end
  return { op = op, raw = raw, invalid = true }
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
          local cycle_raw = opts["cycle_targets"]
          lists[list_name][#lists[list_name] + 1] = {
            raw = line,
            action = action_name,
            opts = opts,
            cond_ast       = opts["if"] and parse_expr(opts["if"]) or nil,
            val_ast        = opts["value"] and parse_expr(opts["value"]) or nil,
            default_ast    = opts["default"] and parse_expr(opts["default"]) or nil,
            var_cond_ast   = opts["condition"] and parse_expr(opts["condition"]) or nil,
            val_else_ast   = opts["value_else"] and parse_expr(opts["value_else"]) or nil,
            target_if      = opts["target_if"] and parse_target_if(opts["target_if"]) or nil,
            cycle_targets  = (cycle_raw == "1" or cycle_raw == "true"),
          }
        end
      end
    end
  end
  return lists
end

----------------------------------------------------------------------
-- Evaluator (Kleene 3-Valued Taint Propagation + Full SimC Ops)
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

local function fp_eq(l, r)
  local scale = math.max(math.abs(l), math.abs(r), 1.0)
  return math.abs(l - r) < 1e-6 * scale
end

local function clear_map(t)
  for k in pairs(t) do
    t[k] = nil
  end
end

local function clear_array(t)
  for i = #t, 1, -1 do
    t[i] = nil
  end
end

local function get_candidate_targets(ctx)
  if type(ctx.enemies) == "table" and #ctx.enemies > 0 then
    return ctx.enemies
  end
  local t = ctx.targets
  if type(t) == "table" then
    if type(t.melee_enemies) == "table" and #t.melee_enemies > 0 then
      return t.melee_enemies
    end
    if type(t.aoe_enemies) == "table" and #t.aoe_enemies > 0 then
      return t.aoe_enemies
    end
    if type(t.enemies) == "table" and #t.enemies > 0 then
      return t.enemies
    end
    if #t > 0 then
      return t
    end
  end
  return nil
end

function M.new_evaluator(resolver_fn)
  local ev = {
    _resolver = resolver_fn,
    _unsupported = {},
    _unsupported_set = {},
    _vars = {},
    _var_defaults = {},
    _var_tainted = {},
  }

  function ev:reset()
    clear_map(self._vars)
    clear_map(self._var_defaults)
    clear_map(self._var_tainted)
    clear_map(self._unsupported_set)
    clear_array(self._unsupported)
    return self
  end

  function ev:record_unsupported(ident, reason)
    local key = tostring(ident)
    if not self._unsupported_set[key] then
      self._unsupported_set[key] = true
      self._unsupported[#self._unsupported + 1] = { expr = key, reason = reason or "unmapped_simc_token" }
    end
  end

  local function eval_node(self, node, ctx)
    if not node then return 1, false end

    local kind = node.kind
    if kind == "num" then
      return node.val, false

    elseif kind == "parse_error" then
      self:record_unsupported(tostring(node.val), "parse_error")
      return 0, true

    elseif kind == "unsupported" then
      self:record_unsupported(tostring(node.val), "syntax_token")
      return 0, true

    elseif kind == "ident" then
      local name = node.val
      local var_name = name:match("^variable%.([%w_]+)$")
      if var_name then
        if self._var_tainted[var_name] then
          return 0, true
        end
        local v = self._vars[var_name]
        if v ~= nil then
          return v, false
        end
        local dv = self._var_defaults[var_name]
        if dv ~= nil then
          return dv, false
        end
        return 0, false
      end
      local val, supported, reason = self._resolver(name, ctx)
      if supported == false then
        self:record_unsupported(name, reason)
        return 0, true
      end
      if type(val) == "number" then return val, false end
      return to_num(val), false

    elseif kind == "func" then
      local v, t = eval_node(self, node.arg, ctx)
      if t then return 0, true end
      local n = (type(v) == "number") and v or to_num(v)
      if node.fn == "floor" then return math.floor(n), false end
      if node.fn == "ceil" then return math.ceil(n), false end
      self:record_unsupported("func:" .. tostring(node.fn), "unsupported_function")
      return 0, true

    elseif kind == "unary" then
      local r, rt = eval_node(self, node.rhs, ctx)
      if rt then return 0, true end
      local op = node.op
      if op == "!" then return (r == 0 or r == false or r == nil) and 1 or 0, false end
      local n = (type(r) == "number") and r or to_num(r)
      if op == "-" then return -n, false end
      if op == "+" then return n, false end
      if op == "@" then return math.abs(n), false end
      return r, false

    elseif kind == "bin" then
      local op = node.op
      if op == "&" then
        local lv, lt = eval_node(self, node.lhs, ctx)
        if not lt and (lv == 0 or lv == false or lv == nil) then
          return 0, false -- Known-false AND short-circuits cleanly
        end
        local rv, rt = eval_node(self, node.rhs, ctx)
        if not rt and (rv == 0 or rv == false or rv == nil) then
          return 0, false
        end
        if lt or rt then
          return 0, true
        end
        return 1, false

      elseif op == "|" then
        local lv, lt = eval_node(self, node.lhs, ctx)
        if not lt and lv ~= 0 and lv ~= false and lv ~= nil then
          return 1, false -- Known-true OR short-circuits cleanly
        end
        local rv, rt = eval_node(self, node.rhs, ctx)
        if not rt and rv ~= 0 and rv ~= false and rv ~= nil then
          return 1, false
        end
        if lt or rt then
          return 0, true
        end
        return 0, false

      elseif op == "^" then
        local lv, lt = eval_node(self, node.lhs, ctx)
        local rv, rt = eval_node(self, node.rhs, ctx)
        if lt or rt then return 0, true end
        return (to_bool(lv) ~= to_bool(rv)) and 1 or 0, false
      end

      local lv, lt = eval_node(self, node.lhs, ctx)
      local rv, rt = eval_node(self, node.rhs, ctx)
      if lt or rt then
        return 0, true
      end
      local l = (type(lv) == "number") and lv or to_num(lv)
      local r = (type(rv) == "number") and rv or to_num(rv)

      if op == "+" then return l + r, false
      elseif op == "-" then return l - r, false
      elseif op == "*" then return l * r, false
      elseif op == "%" then return (r ~= 0) and (l / r) or 0, false
      elseif op == "%%" then return (r ~= 0) and math.fmod(l, r) or 0, false
      -- SimC expressions.cpp: <? is TOK_MAX (max), >? is TOK_MIN (min)
      elseif op == "<?" then return math.max(l, r), false
      elseif op == ">?" then return math.min(l, r), false
      elseif op == "<" then return (l < r) and 1 or 0, false
      elseif op == "<=" then return (l <= r) and 1 or 0, false
      elseif op == ">" then return (l > r) and 1 or 0, false
      elseif op == ">=" then return (l >= r) and 1 or 0, false
      elseif op == "=" or op == "==" then return (math.abs(l - r) < 1e-9) and 1 or 0, false
      elseif op == "!=" then return (math.abs(l - r) >= 1e-9) and 1 or 0, false
      elseif op == "~=" then return fp_eq(l, r) and 1 or 0, false
      elseif op == "~!=" then return (not fp_eq(l, r)) and 1 or 0, false
      elseif op == "~<" then return (l < r and not fp_eq(l, r)) and 1 or 0, false
      elseif op == "~<=" then return (l < r or fp_eq(l, r)) and 1 or 0, false
      elseif op == "~>" then return (l > r and not fp_eq(l, r)) and 1 or 0, false
      elseif op == "~>=" then return (l > r or fp_eq(l, r)) and 1 or 0, false
      end
    end

    return 0, true
  end

  --- Returns (numeric_value, is_tainted).
  function ev:eval_ast(node, ctx)
    return eval_node(self, node, ctx)
  end

  local function exec_variable(self, entry, ctx)
    local name = entry.opts.name
    if not name or name == "" then return end

    if entry.default_ast and self._var_defaults[name] == nil then
      local dv, dt = self:eval_ast(entry.default_ast, ctx)
      self._var_defaults[name] = dt and 0 or to_num(dv)
    end
    local def_val = self._var_defaults[name] or 0
    if self._vars[name] == nil then
      self._vars[name] = def_val
    end

    local op = entry.opts.op or "set"
    local cur = self._vars[name]
    local cur_tainted = self._var_tainted[name] == true

    if op == "reset" then
      self._vars[name] = def_val
      self._var_tainted[name] = false
      return
    elseif op == "print" or op == "report" then
      return
    elseif op == "floor" then
      if entry.val_ast then
        local v, vt = self:eval_ast(entry.val_ast, ctx)
        if vt then self._var_tainted[name] = true; return end
        self._vars[name] = math.floor(to_num(v))
        self._var_tainted[name] = false
      else
        if cur_tainted then return end
        self._vars[name] = math.floor(to_num(cur))
      end
      return
    elseif op == "ceil" then
      if entry.val_ast then
        local v, vt = self:eval_ast(entry.val_ast, ctx)
        if vt then self._var_tainted[name] = true; return end
        self._vars[name] = math.ceil(to_num(v))
        self._var_tainted[name] = false
      else
        if cur_tainted then return end
        self._vars[name] = math.ceil(to_num(cur))
      end
      return
    elseif op == "setif" then
      if not entry.var_cond_ast or not entry.val_ast or not entry.val_else_ast then
        self:record_unsupported("variable." .. name .. ":setif_missing_args", "invalid_variable_setif")
        self._var_tainted[name] = true
        return
      end
      local cv, ct = self:eval_ast(entry.var_cond_ast, ctx)
      if ct then
        self._var_tainted[name] = true
        return
      end
      local chosen_ast = to_bool(cv) and entry.val_ast or entry.val_else_ast
      local v, vt = self:eval_ast(chosen_ast, ctx)
      if vt then
        self._var_tainted[name] = true
      else
        self._vars[name] = to_num(v)
        self._var_tainted[name] = false
      end
      return
    end

    -- Binary / value-based operations
    local val, vt = 0, false
    if entry.val_ast then
      val, vt = self:eval_ast(entry.val_ast, ctx)
    elseif op == "set" then
      val = 1
    else
      self:record_unsupported("variable." .. name .. ":" .. op .. "_missing_value", "invalid_variable_op")
      self._var_tainted[name] = true
      return
    end
    local v = to_num(val)

    if op == "set" then
      if vt then self._var_tainted[name] = true; return end
      self._vars[name] = v
      self._var_tainted[name] = false
      return
    end

    if cur_tainted or vt then
      self._var_tainted[name] = true
      return
    end

    if op == "add" then
      self._vars[name] = cur + v
    elseif op == "sub" then
      self._vars[name] = cur - v
    elseif op == "mul" then
      self._vars[name] = cur * v
    elseif op == "div" then
      self._vars[name] = (v == 0) and 0 or (cur / v)
    elseif op == "pow" then
      self._vars[name] = cur ^ v
    elseif op == "mod" then
      self._vars[name] = (v == 0) and 0 or math.fmod(cur, v)
    elseif op == "min" then
      self._vars[name] = math.min(cur, v)
    elseif op == "max" then
      self._vars[name] = math.max(cur, v)
    else
      self:record_unsupported("variable.op=" .. tostring(op), "unsupported_variable_op")
      self._var_tainted[name] = true
    end
  end

  local function eval_entry_target_if(self, entry, ctx, action_ready_fn, list_name)
    local tif = entry.target_if
    if tif.invalid then
      self:record_unsupported("target_if=" .. tostring(tif.raw), "unsupported_target_if_op")
      return nil
    end

    local candidates = get_candidate_targets(ctx)
    if candidates then
      if tif.op == "max" or tif.op == "min" then
        local best_target = nil
        local best_val = nil
        local cond_ast = entry.cond_ast
        local expr_ast = tif.expr_ast
        local is_max = (tif.op == "max")
        for j = 1, #candidates do
          local cand = candidates[j]
          ctx._eval_target = cand
          local cond_ok = true
          if cond_ast then
            local cv, ct = eval_node(self, cond_ast, ctx)
            cond_ok = (not ct) and cv ~= 0 and cv ~= false and cv ~= nil
          end
          if cond_ok then
            local tv, tt = eval_node(self, expr_ast, ctx)
            if not tt then
              local num = (type(tv) == "number") and tv or to_num(tv)
              if num == num and num ~= math.huge and num ~= -math.huge then
                if best_val == nil or (is_max and num > best_val) or ((not is_max) and num < best_val) then
                  best_val = num
                  best_target = cand
                end
              end
            end
          end
        end
        if best_target ~= nil then
          ctx._eval_target = best_target
          if not action_ready_fn or action_ready_fn(entry.action, entry, ctx) then
            return {
              action = entry.action,
              list = list_name,
              raw = entry.raw,
              opts = entry.opts,
              target = best_target,
              unsupported = self._unsupported,
            }
          end
        end
        return nil
      elseif tif.op == "first" then
        local cond_ast = entry.cond_ast
        local expr_ast = tif.expr_ast
        for j = 1, #candidates do
          local cand = candidates[j]
          ctx._eval_target = cand
          local cond_ok = true
          if cond_ast then
            local cv, ct = eval_node(self, cond_ast, ctx)
            cond_ok = (not ct) and cv ~= 0 and cv ~= false and cv ~= nil
          end
          if cond_ok then
            local tv, tt = eval_node(self, expr_ast, ctx)
            if (not tt) and tv ~= 0 and tv ~= false and tv ~= nil then
              if not action_ready_fn or action_ready_fn(entry.action, entry, ctx) then
                return {
                  action = entry.action,
                  list = list_name,
                  raw = entry.raw,
                  opts = entry.opts,
                  target = cand,
                  unsupported = self._unsupported,
                }
              end
            end
          end
        end
        return nil
      end
      return nil
    end

    -- Graceful fallback to primary target when no candidate enemy list is provided
    ctx._eval_target = nil
    local cond_ok = true
    if entry.cond_ast then
      local cv, ct = eval_node(self, entry.cond_ast, ctx)
      cond_ok = (not ct) and to_bool(cv)
    end
    if cond_ok then
      local tv, tt = eval_node(self, tif.expr_ast, ctx)
      if (not tt) and (tif.op ~= "first" or to_bool(tv)) then
        if not action_ready_fn or action_ready_fn(entry.action, entry, ctx) then
          return {
            action = entry.action,
            list = list_name,
            raw = entry.raw,
            opts = entry.opts,
            target = (type(ctx.targets) == "table" and ctx.targets.primary) or nil,
            unsupported = self._unsupported,
          }
        end
      end
    end
    return nil
  end

  local function eval_entry_cycle(self, entry, ctx, action_ready_fn, list_name)
    local candidates = get_candidate_targets(ctx)
    if candidates then
      local cond_ast = entry.cond_ast
      for j = 1, #candidates do
        local cand = candidates[j]
        ctx._eval_target = cand
        local cond_ok = true
        if cond_ast then
          local cv, ct = eval_node(self, cond_ast, ctx)
          cond_ok = (not ct) and cv ~= 0 and cv ~= false and cv ~= nil
        end
        if cond_ok then
          if not action_ready_fn or action_ready_fn(entry.action, entry, ctx) then
            return {
              action = entry.action,
              list = list_name,
              raw = entry.raw,
              opts = entry.opts,
              target = cand,
              unsupported = self._unsupported,
            }
          end
        end
      end
      return nil
    end

    -- Graceful fallback to primary target when no candidate enemy list is provided
    ctx._eval_target = nil
    local cond_ok = true
    if entry.cond_ast then
      local cv, ct = eval_node(self, entry.cond_ast, ctx)
      cond_ok = (not ct) and to_bool(cv)
    end
    if cond_ok and (not action_ready_fn or action_ready_fn(entry.action, entry, ctx)) then
      return {
        action = entry.action,
        list = list_name,
        raw = entry.raw,
        opts = entry.opts,
        target = (type(ctx.targets) == "table" and ctx.targets.primary) or nil,
        unsupported = self._unsupported,
      }
    end
    return nil
  end

  local function run_list_inner(self, entries, list_name, lists, ctx, action_ready_fn, depth)
    if depth > 8 then return nil end
    local prev_action = ctx._current_action
    local prev_target = ctx._eval_target
    for i = 1, #entries do
      local entry = entries[i]
      local act = entry.action
      ctx._current_action = act
      if entry.target_if and act ~= "variable" and act ~= "call_action_list" and act ~= "run_action_list" then
        local hit = eval_entry_target_if(self, entry, ctx, action_ready_fn, list_name)
        ctx._eval_target = prev_target
        if hit then
          ctx._current_action = prev_action
          return hit
        end
      elseif entry.cycle_targets and act ~= "variable" and act ~= "call_action_list" and act ~= "run_action_list" then
        local hit = eval_entry_cycle(self, entry, ctx, action_ready_fn, list_name)
        ctx._eval_target = prev_target
        if hit then
          ctx._current_action = prev_action
          return hit
        end
      elseif entry.target_if and entry.target_if.invalid then
        self:record_unsupported("target_if=" .. tostring(entry.target_if.raw), "unsupported_target_if_op")
      else
        local cond_ok = true
        if entry.cond_ast then
          local cv, ct = eval_node(self, entry.cond_ast, ctx)
          cond_ok = (not ct) and cv ~= 0 and cv ~= false and cv ~= nil
        end

        if act == "variable" and entry.opts.name then
          if cond_ok then
            exec_variable(self, entry, ctx)
          end
        elseif act == "call_action_list" and entry.opts.name then
          if cond_ok then
            local sub = lists[entry.opts.name]
            if sub then
              local hit = run_list_inner(self, sub, entry.opts.name, lists, ctx, action_ready_fn, depth + 1)
              if hit then
                ctx._current_action = prev_action
                ctx._eval_target = prev_target
                return hit
              end
            end
          end
        elseif act == "run_action_list" and entry.opts.name then
          if cond_ok then
            local sub = lists[entry.opts.name]
            local hit = sub and run_list_inner(self, sub, entry.opts.name, lists, ctx, action_ready_fn, depth + 1) or nil
            ctx._current_action = prev_action
            ctx._eval_target = prev_target
            return hit
          end
        elseif cond_ok then
          if not action_ready_fn or action_ready_fn(act, entry, ctx) then
            ctx._current_action = prev_action
            ctx._eval_target = prev_target
            return {
              action = act,
              list = list_name,
              raw = entry.raw,
              opts = entry.opts,
              unsupported = self._unsupported,
            }
          end
        end
      end
    end
    ctx._current_action = prev_action
    ctx._eval_target = prev_target
    return nil
  end

  --- Run compiled APL lists and return the first ready action + trace.
  function ev:run(lists, ctx, action_ready_fn, start_list, depth)
    depth = depth or 0
    if depth > 8 then return nil end
    if depth == 0 then
      self:reset()
    end
    local list_name = start_list or "default"
    local entries = lists[list_name]
    if not entries then return nil end

    ctx = ctx or {}
    if depth == 0 then
      local prev_action = ctx._current_action
      local prev_target = ctx._eval_target
      local ok, res = pcall(run_list_inner, self, entries, list_name, lists, ctx, action_ready_fn, depth)
      ctx._current_action = prev_action
      ctx._eval_target = prev_target
      if not ok then
        error(res, 0)
      end
      return res
    end
    return run_list_inner(self, entries, list_name, lists, ctx, action_ready_fn, depth)
  end

  function ev:unsupported_list()
    return self._unsupported
  end

  return ev
end

return M
