-- Hardened Kong only (post-function, access phase, route "orders").
-- OWASP API1: a user may read only their own orders.
-- Runs after the jwt plugin has verified the token's signature and expiry, so the claims
-- decoded here are trusted. Written for Kong's Lua sandbox: no require(), no ngx.*.

local function b64url_decode(s)
  local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  local map = {}
  for i = 1, 64 do map[alphabet:sub(i, i)] = i - 1 end
  local out, bits, nbits = {}, 0, 0
  for i = 1, #s do
    local v = map[s:sub(i, i)]
    if v then
      bits = bits * 64 + v
      nbits = nbits + 6
      if nbits >= 8 then
        nbits = nbits - 8
        out[#out + 1] = string.char(math.floor(bits / 2 ^ nbits) % 256)
        bits = bits % 2 ^ nbits
      end
    end
  end
  return table.concat(out)
end

-- Kong caches the returned function and calls it once per request.
return function()
local token = kong.ctx.shared.authenticated_jwt_token
if not token then
  local h = kong.request.get_header("authorization") or ""
  token = h:match("^[Bb]earer%s+(.+)$")
end
local payload = token and token:match("^[^.]+%.([^.]+)%.") or nil
local claims = payload and b64url_decode(payload) or ""
local username = claims:match('"username"%s*:%s*"([^"]*)"')
local user_in_path = kong.request.get_path():match("^/api/users/([^/]+)/orders")

if not username or not user_in_path or username ~= user_in_path then
  return kong.response.exit(403, { message = "You cannot access another user's orders" })
end
end
