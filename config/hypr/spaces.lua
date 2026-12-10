-- macOS "Spaces" mantığı:
--   * Her ekranın kendi masaüstü listesi vardır; geçiş yalnızca odaktaki ekranı değiştirir.
--   * Masaüstü yalnızca Mission Control'deki + ile eklenir, üzerindeki × ile silinir. Kaydırma/tilt uçlarda durur.
--   * Boş masaüstleri silinene kadar kalır (yeniden başlatmada da).
-- Hyprland'de masaüstü numaraları ekranlar arasında ortak olduğu için her ekrana 10'luk bir aralık ayrılır
-- (1-10 dahili ekran, 11-20 ilk harici ekran, …). Arayüzde numara değil, ekrandaki SIRA gösterilir.
-- Dışarıdan çağrı:  hyprctl eval 'TahoeSpaces.add("DP-1")'
local PER = 10
local FILE = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/tahoe/spaces.state"
local S = {}
local mons = {}    -- ekran kimliği → { slot = n, ids = { … } }
local rules = {}   -- masaüstü numarası → Hyprland kuralı

-- ---- ekran kimliği ----
-- Harici ekranın bağlantı adı (DP-1, DP-2…) sürücü/çekirdek güncellemesinde ya da başka porta takınca değişebilir.
-- Bu yüzden kayıtlar açıklamasıyla ("desc:Marka Model Seri") tutulur; Hyprland kuralları bu biçimi doğrudan kabul eder.
-- Dahili ekranın adı sabittir. Aynı açıklamalı iki ekran takılıysa (serisiz aynı modeller) bağlantı adına düşülür.
local function key_of(mon)
  local d = mon.description
  if mon.name:match("^eDP") or not d or d == "" then return mon.name end
  local same = 0
  for _, other in ipairs(hl.get_monitors()) do
    if other.description == d then same = same + 1 end
  end
  if same > 1 then return mon.name end
  return "desc:" .. d
end

local function monitor_named(name)
  for _, m in ipairs(hl.get_monitors()) do
    if m.name == name then return m end
  end
end

-- ---- kayıt: her satır "ekran<TAB>dilim<TAB>numara numara …" (eski biçim: boşlukla ayrılmış bağlantı adı) ----
local function load()
  local f = io.open(FILE, "r")
  if not f then return end
  for line in f:lines() do
    local name, slot, rest = line:match("^([^\t]+)\t(%d+)\t(.*)$")   -- açıklamada boşluk olabilir → sekme
    if not name then name, slot, rest = line:match("^(%S+)%s+(%d+)%s*(.*)$") end
    if name then
      local ids = {}
      for id in rest:gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
      mons[name] = { slot = tonumber(slot), ids = ids }
    end
  end
  f:close()
end

local function save()
  os.execute("mkdir -p '" .. FILE:match("^(.*)/") .. "'")
  local f = io.open(FILE, "w")
  if not f then return end
  for name, m in pairs(mons) do f:write(name, "\t", m.slot, "\t", table.concat(m.ids, " "), "\n") end
  f:close()
end

-- ---- Hyprland kuralları: listedeki her masaüstü kalıcıdır ve kendi ekranına bağlıdır ----
local function set_rule(id, name, first)
  if rules[id] then rules[id]:set_enabled(false) end
  rules[id] = hl.workspace_rule({ workspace = tostring(id), monitor = name, persistent = true, default = first })
end

local function drop_rule(id)
  if rules[id] then rules[id]:set_enabled(false); rules[id] = nil end
end

local function apply(name)
  -- liste her zaman numara sırasındadır: Hyprland geçiş animasyonunun yönünü ve yerleşik kaydırmayı numaraya göre seçer.
  -- Mission Control'de yeniden sıralama numarayı değil, masaüstünün PENCERELERİNİ yeni numaraya taşır (aşağıda place()).
  table.sort(mons[name].ids)
  for i, id in ipairs(mons[name].ids) do set_rule(id, name, i == 1) end
end

local function free_slot(want)
  local used = {}
  for _, m in pairs(mons) do used[m.slot] = true end
  local s = want
  while used[s] do s = s + 1 end
  return s
end

-- ekranı tanı (ilk kez görülüyorsa bir dilim ve tek masaüstü ver); 0. dilim dahili ekrana ayrılır
-- Dönüş: ekranın kaydı ve kimliği
local function ensure(mon)
  if mon.name:match("^HEADLESS") then return nil end
  local key = key_of(mon)
  if mons[key] then return mons[key], key end
  if mons[mon.name] then
    -- eski kayıt bağlantı adıyla tutulmuş: aynı porttaki ekranın kimliğine bir kez taşınır
    mons[key], mons[mon.name] = mons[mon.name], nil
  else
    local slot = free_slot(mon.name:match("^eDP") and 0 or 1)
    mons[key] = { slot = slot, ids = { slot * PER + 1 } }
  end
  apply(key); save()
  return mons[key], key
end

local function owner(id)
  for name, m in pairs(mons) do
    for i, v in ipairs(m.ids) do if v == id then return name, i end end
  end
end

local function exists(id)
  for _, w in ipairs(hl.get_workspaces()) do if w.id == id then return true end end
  return false
end

local function free_id(m)
  for id = m.slot * PER + 1, m.slot * PER + PER do
    if not owner(id) and not exists(id) then return id end
  end
end

-- ekrandaki masaüstleri, kullanıcının seçtiği sırayla (kayıtta olmayanlar, ör. takılı olmayan ekrandan gelenler, numara sırasıyla sona eklenir)
local function on_monitor(name)
  local present = {}
  for _, w in ipairs(hl.get_workspaces()) do
    if w.id and w.id > 0 and w.monitor and w.monitor.name == name then present[w.id] = true end   -- özel alanda id yok (nil)
  end
  local out, seen = {}, {}
  local mon = monitor_named(name)
  local rec = mon and mons[key_of(mon)]
  if rec then
    for _, id in ipairs(rec.ids) do
      if present[id] then out[#out + 1] = id; seen[id] = true end
    end
  end
  local rest = {}
  for id in pairs(present) do if not seen[id] then rest[#rest + 1] = id end end
  table.sort(rest)
  for _, id in ipairs(rest) do out[#out + 1] = id end
  return out
end

-- listede olmayan mevcut masaüstlerini (ör. ilk geçişte "2") ekranın aralığına al
local function adopt()
  local list = {}
  for _, w in ipairs(hl.get_workspaces()) do
    if w.id and w.id > 0 and w.monitor and not owner(w.id) then list[#list + 1] = { id = w.id, mon = w.monitor, windows = w.windows } end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  for _, w in ipairs(list) do
    local m, key = ensure(w.mon)
    if m then
      local base, id = m.slot * PER, w.id
      if id <= base or id > base + PER then
        -- boş olan ilk masaüstüne denk gelen aralık dışı masaüstü doğrudan onun numarasını alır
        local first = m.ids[1]
        id = (first and not exists(first)) and first or free_id(m)
        if id then
          hl.dispatch(hl.dsp.workspace.change_id({ workspace = w.id, id = id }))
        end
      end
      if id then
        if not owner(id) then m.ids[#m.ids + 1] = id end
        apply(key)
      end
    end
  end
  save()
end

local function sync()
  for _, m in ipairs(hl.get_monitors()) do ensure(m) end
  adopt()
  S.normalize()
end

-- ---- kullanıcı eylemleri ----
local function focused()
  local mon = hl.get_active_monitor()
  if mon and mon.active_workspace then return mon, mon.active_workspace.id end
end

-- ileri/geri: uçlarda durur, yeni masaüstü açmaz
function S.step(dir)
  local mon, cur = focused()
  if not mon then return end
  local ids = on_monitor(mon.name)
  for i, id in ipairs(ids) do
    if id == cur then
      if ids[i + dir] then hl.dispatch(hl.dsp.focus({ workspace = ids[i + dir] })) end
      return
    end
  end
end

-- odaktaki ekranın n. masaüstüne geç / pencereyi oraya taşı
function S.go(n)
  local mon = focused()
  local id = mon and on_monitor(mon.name)[n]
  if id then hl.dispatch(hl.dsp.focus({ workspace = id })) end
end

function S.move(n)
  local mon = focused()
  local id = mon and on_monitor(mon.name)[n]
  if id then hl.dispatch(hl.dsp.window.move({ workspace = id })) end
end

-- ---- içerik taşıma: masaüstünün numarası değil, içindeki pencereler yer değiştirir ----
local function addr_of(a) return tostring(a):match("^0x") and a or ("0x" .. a) end

local function log(msg)
  local f = io.open((os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/tahoe-mc.log", "a")
  if f then f:write(os.date("%H:%M:%S "), "lua: ", msg, "\n"); f:close() end
end

local function sorted_copy(t)
  local c = {}
  for i, v in ipairs(t) do c[i] = v end
  table.sort(c)
  return c
end

-- verilen numaraların (verilen sırayla) içeriği: her biri için pencere adresleri ve etkin olup olmadığı
local function contents(ids)
  local by, act = {}, {}
  for _, w in ipairs(hl.get_windows()) do
    local id = w.workspace and w.workspace.id
    if id and id > 0 then by[id] = by[id] or {}; by[id][#by[id] + 1] = w.address end   -- özel alanda id yok
  end
  for _, m in ipairs(hl.get_monitors()) do
    if m.active_workspace and m.active_workspace.id then act[m.active_workspace.id] = true end
  end
  local out = {}
  for i, id in ipairs(ids) do out[i] = { wins = by[id] or {}, active = act[id] or false } end
  return out
end

-- içerikleri sırayla numaralara yerleştir: pencereleri yeni numaraya taşır, etkin olan içeriğin yeni numarasına geçer
local function place(ids, list)
  local back = hl.get_active_monitor()
  local cur = {}
  for _, w in ipairs(hl.get_windows()) do cur[w.address] = w.workspace and w.workspace.id end
  for k, c in ipairs(list) do
    for _, a in ipairs(c.wins) do
      if cur[a] ~= ids[k] then
        hl.dispatch(hl.dsp.window.move({ workspace = ids[k], follow = false, window = "address:" .. addr_of(a) }))
      end
    end
  end
  for k, c in ipairs(list) do
    if c.active then hl.dispatch(hl.dsp.focus({ workspace = ids[k] })) end
  end
  if back then hl.dispatch(hl.dsp.focus({ monitor = back.name })) end
end

local function index_of(t, v)
  for i, x in ipairs(t) do if x == v then return i end end
end

-- başka ekrana taşı: masaüstünün içeriği hedef ekranın pos. sırasına girer, kaynak ekranın sonraki masaüstleri birer yukarı kayar
-- (kaynakta en yüksek numara kapanır). Numaralar hep sıralı kalır, hiçbir masaüstü yeniden adlandırılmaz.
local function transfer(id, to_mon, pos)
  local from_key = owner(id)
  local m, to_key = ensure(to_mon)
  if not from_key or not m or from_key == to_key then log("taşıma yok sayıldı: " .. tostring(id)); return end
  local ia = sorted_copy(mons[from_key].ids)
  if #ia < 2 or #mons[to_key].ids >= PER then log("taşıma reddedildi (son masaüstü ya da hedef dolu): " .. tostring(id)); return end
  local newid
  local top = 0
  for _, v in ipairs(m.ids) do if v > top then top = v end end
  if top + 1 <= m.slot * PER + PER and not owner(top + 1) and not exists(top + 1) then newid = top + 1 else newid = free_id(m) end
  if not newid then log("hedefte boş numara yok"); return end
  local back = hl.get_active_monitor()

  -- önce hedef: yeni numarayı ekle, içeriği sırasına koy
  local ib = sorted_copy(m.ids)
  local cb = contents(ib)
  local fa = index_of(ia, id)
  local ca = contents(ia)
  local item = table.remove(ca, fa)
  local was_active = item.active
  item.active = false
  m.ids[#m.ids + 1] = newid
  apply(to_key)
  local ib2 = sorted_copy(m.ids)
  table.insert(cb, math.max(1, math.min(pos or (#cb + 1), #cb + 1)), item)
  place(ib2, cb)

  -- sonra kaynak: içerikler boşalan yeri doldurur, en yüksek numara kapanır
  if was_active and #ca > 0 then ca[math.min(fa, #ca)].active = true end   -- taşınan açıktıysa komşusuna geç
  local keep = {}
  for k = 1, #ca do keep[k] = ia[k] end
  place(keep, ca)
  local last = ia[#ia]
  local _, li = owner(last)
  if li then table.remove(mons[from_key].ids, li) end
  drop_rule(last)
  apply(from_key)
  save()
  if back then hl.dispatch(hl.dsp.focus({ monitor = back.name })) end
end

-- sürükle-bırak: id masaüstünü, target masaüstünün sırasına taşır. Aynı ekranda içerikler kayar (numaralar sıralı kalır);
-- target başka ekrandaysa masaüstü o ekrana, o sıraya geçer.
function S.reorder(id, target)
  local name, from = owner(id)
  local name2, to = owner(target)
  if not name or not name2 or id == target then return end
  if name ~= name2 then
    for _, mon in ipairs(hl.get_monitors()) do
      if key_of(mon) == name2 then transfer(id, mon, index_of(sorted_copy(mons[name2].ids), target)); return end
    end
    return
  end
  local ids = sorted_copy(mons[name].ids)
  local f, t = index_of(ids, id), index_of(ids, target)
  local list = contents(ids)
  table.insert(list, t, table.remove(list, f))
  place(ids, list)
end

-- "+" üzerine bırakma: masaüstünü verilen ekranın sonuna taşır (aynı ekransa bir şey yapmaz)
function S.send(id, name)
  local mon = monitor_named(name)
  if mon then transfer(id, mon) end
end

-- + : ekrana yeni masaüstü ekle (verilirse bir pencereyi de oraya taşı); geçiş yapmaz. Yeni masaüstü her zaman sondadır.
function S.add(name, address)
  local mon = monitor_named(name)
  if not mon then return end
  local m, key = ensure(mon)
  if not m or #on_monitor(name) >= PER then return end
  local top = 0
  for _, v in ipairs(m.ids) do if v > top then top = v end end
  local id = (top + 1 <= m.slot * PER + PER and not owner(top + 1) and not exists(top + 1)) and top + 1 or free_id(m)
  if not id then return end
  local old = sorted_copy(m.ids)
  m.ids[#m.ids + 1] = id
  apply(key)
  if id < old[#old] then
    -- numara sona düşmüyorsa (aralık dolmuş) içerikler birer kayar, boş masaüstü sona gelir
    local list = contents(old)
    list[#list + 1] = { wins = {}, active = false }
    place(sorted_copy(m.ids), list)
    id = sorted_copy(m.ids)[#m.ids]
  end
  save()
  if address then hl.dispatch(hl.dsp.window.move({ workspace = id, follow = false, window = "address:" .. address })) end
end

-- eski kayıtlar numara sırasında değilse (önceki sürümde sıra ayrı tutuluyordu) görünen sırayı koruyarak numaralara yerleştirir
function S.normalize()
  for _, mon in ipairs(hl.get_monitors()) do
    local key = mons[key_of(mon)] and key_of(mon)
    if key then
      local order = mons[key].ids
      local sorted = sorted_copy(order)
      local same = true
      for i, v in ipairs(order) do if v ~= sorted[i] then same = false end end
      if not same then
        place(sorted, contents(order))
        mons[key].ids = sorted
        apply(key)
        save()
      end
    end
  end
end

-- × : masaüstünü sil; pencereleri soldakine (ilkse sağdakine) geçer. Ekranın son masaüstü silinemez.
function S.remove(id)
  local mon
  for _, w in ipairs(hl.get_workspaces()) do
    if w.id == id and w.monitor then mon = w.monitor end
  end
  if not mon then return end
  local ids, target = on_monitor(mon.name), nil
  if #ids < 2 then return end
  for i, v in ipairs(ids) do if v == id then target = ids[i - 1] or ids[i + 1] end end
  local moving = {}
  for _, w in ipairs(hl.get_windows()) do
    if w.workspace and w.workspace.id == id then moving[#moving + 1] = w.address end
  end
  for _, a in ipairs(moving) do
    local sel = tostring(a):match("^0x") and a or ("0x" .. a)
    hl.dispatch(hl.dsp.window.move({ workspace = target, follow = false, window = "address:" .. sel }))
  end
  local name, i = owner(id)
  if name then table.remove(mons[name].ids, i) end
  drop_rule(id)
  if mon.active_workspace and mon.active_workspace.id == id then
    local back = hl.get_active_monitor()
    hl.dispatch(hl.dsp.focus({ workspace = target }))
    if back and back.name ~= mon.name then hl.dispatch(hl.dsp.focus({ monitor = back.name })) end
  end
  if name then apply(name) end
  save()
end

S.sync = sync
load()
for name in pairs(mons) do apply(name) end
-- yapılandırma yeniden yüklenince ekranlar zaten vardır; ilk açılışta ise olaylarla gelir
local function later() hl.timer(sync, { timeout = 600, type = "oneshot" }) end
hl.on("monitor.added", later)
hl.on("hyprland.start", later)
if #hl.get_monitors() > 0 then later() end

TahoeSpaces = S
return S
