---@meta
-- Minimal host declarations for the example when the UE4SS SDK is absent.

---@param run fun()
---@param method? integer
function ExecuteInGameThread(run, method) end

---@param milliseconds integer
---@param run fun()
function ExecuteWithDelay(milliseconds, run) end

---@type (fun(milliseconds: integer, run: fun()))?
ExecuteInGameThreadWithDelay = nil
