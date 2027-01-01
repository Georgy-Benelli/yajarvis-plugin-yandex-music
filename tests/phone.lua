-- Lua 5.4. Сеть и хранилище имитируются, реальные вызовы исключены.
local messages = {}
local codec = json
  or {
    encode = function(value)
      messages[#messages + 1] = value
      return tostring(#messages)
    end,
    decode = function(key)
      if key == "[]" then return {} end
      return assert(messages[tonumber(key)])
    end,
  }
local db = {
  accounts = {
    { id = "one", label = "Аня", voiceprint_id = "va", token = "dummy-one" },
    { id = "two", label = "Дима", voiceprint_id = "vd", token = "dummy-two" },
  },
  active_account_id = "one",
}
local now, seq, out, handlers, closed, timer = 1700000000000, 0, {}, {}, {}
jarvis = {
  json = codec,
  settings = {},
  now = function()
    return now
  end,
  random = math.random,
  norm = tostring,
  status = function() end,
  audio = { stop = function() end },
  log = function(v)
    assert(not v:find("dummy") and not v:find("1234") and not v:find("private"))
  end,
  store = {
    get = function(k)
      return db[k]
    end,
    set = function(k, v)
      db[k] = v
    end,
  },
  timers = {
    every = function()
      return 1
    end,
    after = function(_, f)
      timer = f
      return 2
    end,
    cancel = function() end,
  },
  ws = {
    open = function(url, _, f)
      assert(url == "wss://uniproxy.alice.ya.ru/uni.ws")
      seq = seq + 1
      handlers[seq] = f
      return seq
    end,
    send = function(id, s)
      assert(not closed[id])
      out[#out + 1] = codec.decode(s).event
      return true
    end,
    close = function(id)
      closed[id] = true
    end,
  },
}
local function setup()
  local p = dofile("main.lua")
  p.init()
  return p
end
local p = setup()
local function panel(step, value)
  local r = p.panel_action({ action = "phone-settings", step = step or "", value = value or "" })
  assert(not r.message:find("dummy"))
  if r.prompt then
    assert(r.prompt.type == "select" and #r.prompt.options > 0 and #r.prompt.options <= 100)
    for _, o in ipairs(r.prompt.options) do
      assert(utf8.len(o.label) <= 120 and not o.label:find("dummy") and not o.value:find("dummy"))
    end
  end
  return r
end
local function open(id)
  handlers[id]({ id = id, type = "open" })
end
local function reply(text, ref)
  local packet = {
    directive = {
      header = { name = "VinsResponse", refMessageId = ref or out[#out].header.messageId },
      payload = { response = { card = { text = text } } },
    },
  }
  handlers[seq]({ id = seq, type = "text", data = codec.encode(packet) })
end
local function voice(id, confident)
  return p.command(
    "где мой телефон",
    { speaker = { id = id, name = "Аня", confident = confident } }
  )
end
local function check_call(token)
  open(seq)
  local n = #out
  open(seq)
  assert(#out == n and out[n - 1].payload.auth_token == token)
  local request = out[n].payload.request
  assert(request.additional_options.oauth_token == token and request.voice_session == false)
  assert(request.event.text == "Найди мой телефон")
  reply("wrong", "other")
  assert(not closed[seq])
  reply("звоню private")
  assert(closed[seq])
  open(seq)
  assert(#out == n)
end

-- Выключено при установке, проверка номера тоже недоступна.
assert(p.command("позвони мне") == nil and panel().prompt.step == "mode")
panel("lookup", "one")
assert(panel("mode", "fixed").prompt.step == "fixed")
panel("fixed", "two")
for _, text in ipairs({
  "не позвони мне",
  "позвони маме",
  "позвони мне завтра",
  "позвони мне 123",
  "песня позвони мне",
  "найди телефон жены",
}) do
  p.command(text)
end
assert(seq == 0 and db.active_account_id == "one")
assert(p.command("алиса пожалуйста позвони мне") == "Ищу телефон.")
voice("va", true)
assert(seq == 1)
check_call("dummy-two")
p.stop()
p = setup()
now = now + 59999
assert(p.command("где мой айфон"):find("минуту") and seq == 1)
now = now + 1

-- Проверка не звонит и не влияет на окно защиты. Номер целиком не возвращается.
assert(panel("mode", "lookup").prompt.step == "lookup")
assert(panel("lookup", "one").prompt.step == "result")
open(seq)
assert(out[#out].payload.request.event.text == "Подскажи мой номер телефона")
reply("private +7 (900) 000-12-34")
assert(panel("result", "one").message == "+7 *** *** 12 34")
panel("lookup", "one")
open(seq)
reply("private 89000001234 или 123")
assert(not panel("result", "one").message:find("12 34"))
assert(panel("mode", "voice").prompt.step == "confirm")
panel("confirm", "yes")
p.stop()
p = setup()
local before = seq
p.command("позвони мне")
voice("va", false)
voice("wrong", true)
voice("", true)
assert(seq == before)
voice("va", true)
check_call("dummy-one")
now = now + 60000
voice("vd", true)
check_call("dummy-two")
now = now + 60000

-- Смена режима, удаление аккаунта, запоздалый open, ошибка записи.
local count = #out
voice("va", true)
panel("mode", "off")
open(seq)
assert(closed[seq] and #out == count)
panel("fixed", "two")
p.command("найди мой телефон")
timer()
open(seq)
assert(closed[seq] and #out == count)
p.command("найди мой телефон")
p.stop()
open(seq)
assert(closed[seq] and #out == count)
table.remove(db.accounts)
p = setup()
before = seq
assert(p.command("найди мой телефон"):find("аккаунт") and seq == before)
panel("fixed", "one")
jarvis.store.set = function() end
p.command("позвони мне")
open(seq)
assert(closed[seq] and #out == count + 1 and out[#out].header.name == "SynchronizeState")
p.stop()
jarvis.ws = nil
p = setup()
assert(p.command("позвони мне") == nil and panel().message:find("WebSocket"))
print("Yandex Music phone search tests passed")
