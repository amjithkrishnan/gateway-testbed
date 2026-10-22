-- Hardened Kong only (post-function, access phase, route "items-write").
-- OWASP API3: POST /api/items accepts only the CreateItem fields, with the same rules as
-- backend/openapi.yaml, the API Gateway model and the SCG validator:
--   object; only name, description, price; name 1-100 chars; description <= 1000; price >= 0.

-- Kong caches the returned function and calls it once per request.
return function()
local body, err = kong.request.get_body("application/json")
local problems = {}

if type(body) ~= "table" then
  problems[#problems + 1] = "body must be a JSON object"
else
  local allowed = { name = true, description = true, price = true }
  for k, _ in pairs(body) do
    if not allowed[k] then problems[#problems + 1] = "unknown field: " .. tostring(k) end
  end
  if type(body.name) ~= "string" or #body.name < 1 or #body.name > 100 then
    problems[#problems + 1] = "name must be a string of 1-100 characters"
  end
  if body.description ~= nil and (type(body.description) ~= "string" or #body.description > 1000) then
    problems[#problems + 1] = "description must be a string of at most 1000 characters"
  end
  if type(body.price) ~= "number" or body.price < 0 then
    problems[#problems + 1] = "price must be a number >= 0"
  end
end

if #problems > 0 then
  table.sort(problems)
  return kong.response.exit(400, { message = table.concat(problems, "; ") })
end
end
