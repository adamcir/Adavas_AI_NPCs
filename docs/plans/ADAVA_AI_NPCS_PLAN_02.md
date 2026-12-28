# Adava's AI NPCs — plán implementace pro Codex

**Zadání:** Nevyvíjej monolitický addon s pevně zabudovanými NPC. Vytvoř **znovupoužitelné API / framework s loaderem**, na kterém mohou nezávislé Garry's Mod addony registrovat vlastní AI NPC. Jako první ukázku vytvoř **druhý, samostatný addon** s jednoduchým NPC používajícím model Dr. Kleinera (`models/kleiner.mdl`).

**Výchozí stav:** LuaSocket pro GMod Windows x64 má uživatel sestavený. Neimplementuj jej znovu. Před použitím ověř skutečné názvy modulů, realm a dostupnost API v cílové instalaci. Nevyžaduj Ollamu pro základní fungování.

## 0. Pokyny pro Codex

1. Nejprve prozkoumej aktuální repozitář, stávající Lua addon, případné původní Mario AI NPC a závislosti. Zachovej existující funkce, pokud jsou kompatibilní. Nevymýšlej, že soubory existují; přizpůsob strukturu realitě.
2. Implementuj **dva oddělené GMod addony**: `adava_ai_core` (API, loader, subsystémy) a `adava_ai_kleiner_demo` (pouze demonstrace využití veřejného API). Je-li vhodnější mít je v jednom monorepu, stále musí jít o dvě samostatné složky instalovatelné do `garrysmod/addons/`.
3. V první iteraci dokonči funkční **offline MVP**: loader, registrace typů NPC, spawn Dr. Kleinera, základní autonomní chování, navigace, jednoduché vnímání, debug a ošetření chyb. AI bridge/LLM připojuj až potom.
4. Zapisuj změny do dokumentace, vytvoř testovací scénáře a uveď, co je skutečně ověřené v GModu a co vyžaduje ruční test.
5. Nevytvářej umělou závislost na demonstračním addonu: core musí fungovat samostatně a neobsahovat žádnou konkrétní NPC postavu.

## 1. Rozdělení projektu

### Addon A — `adava_ai_core` (framework / API)

Obsahuje:

- Inicializaci a **loader** modulů, jednoznačné pořadí načítání a správné rozdělení `shared` / `server` / `client`.
- Veřejné jmenné prostory API, například `AdavaAI` a `AdavaAI.NPC` (názvy sjednoť v celém projektu).
- Registr NPC definic, validaci konfigurace, vytváření a rušení instancí, životní cyklus.
- Základní **NextBot controller** a rozhraní pro senzory, navigaci, akce, chování, osobnost, paměť, sociální vztahy a animace.
- Bezpečné napojení na transport/AI bridge přes volitelný adaptér; bez backendu musí existovat lokální rozhodování.
- Diagnostiku, konfigurační proměnné a veřejné hooky/události.
- Mechanismus rozšíření: jiné addony registrují definice a volitelné vlastní akce/behaviory přes veřejné API, nikoli úpravami core souborů.

**Core neobsahuje:** Kleinera, specifický NPC model, pevně zabudované charaktery ani ukázkové NPC v hlavním spawn menu.

### Addon B — `adava_ai_kleiner_demo` (ukázková NPC)

Obsahuje:

- Jednu definici NPC: `adava_kleiner` (stabilní unikátní ID).
- Model `models/kleiner.mdl`.
- Základní osobnost: zvědavý, mírumilovný, přátelský vědec; výchozí hodnoty nastavitelné v definici.
- Jednoduché chování: idle, rozhlížení, náhodné procházení v bezpečném okolí, pozorování blízkého hráče, případně přiblížení k hráči bez obtěžujícího pronásledování.
- Jednoduché reakce na překážku, neplatnou cestu a ztrátu cíle.
- Vlastní spawnable entitu nebo položku v NPC/NextBot spawn menu, která vytváří NPC **přes core API**.
- Přehlednou ukázku, jak autor třetího addonu zaregistruje další NPC bez změn v core.

Pokud core není přítomné, demo addon má vypsat **jedno srozumitelné upozornění** a nepadat do nekonečných chyb.

## 2. Doporučená struktura monorepa

```text
adavas-ai-npcs/
├── adava_ai_core/                      # addon A
│   └── lua/
│       ├── autorun/adava_ai_loader.lua
│       ├── adava_ai/
│       │   ├── sh_api.lua
│       │   ├── sh_registry.lua
│       │   ├── sh_config.lua
│       │   ├── sv_manager.lua
│       │   ├── sv_perception.lua
│       │   ├── sv_navigation.lua
│       │   ├── sv_actions.lua
│       │   ├── sv_behavior.lua
│       │   ├── sv_memory.lua
│       │   ├── sv_transport.lua
│       │   ├── cl_debug.lua
│       │   └── sh_hooks.lua
│       └── entities/adava_ai_base/
│           ├── shared.lua
│           ├── init.lua
│           └── cl_init.lua
├── adava_ai_kleiner_demo/              # addon B
│   └── lua/
│       ├── autorun/server/adava_kleiner_register.lua
│       └── entities/adava_ai_kleiner/
│           ├── shared.lua
│           ├── init.lua
│           └── cl_init.lua
├── bridge/                             # pozdější volitelná služba
├── docs/
│   ├── API.md
│   ├── INSTALL.md
│   ├── ARCHITECTURE.md
│   └── TESTING.md
└── README.md
```

Struktura je návrh; respektuj skutečné konvence GMod scripted entities a NextBot. Vyřeš pořadí načítání mezi addony robustně: nepředpokládej abecední pořadí autorun souborů. Pokud registrace při startu proběhne před core, použij zdokumentovaný bezpečný mechanismus odložené registrace / retry s limitem, nikoli trvalý timer bez kontroly.

## 3. Veřejné API (návrh kontraktu)

Implementuj malé, stabilní, dokumentované API. Přesná signatura může být upravena při implementaci, ale **demo musí používat pouze toto veřejné API**:

```lua
-- Registrace definice z druhého addonu (ilustrační kontrakt)
AdavaAI.NPC.Register("adava_kleiner", {
    name = "Adava AI — Dr. Kleiner",
    model = "models/kleiner.mdl",
    personality = {
        curiosity = 0.8,
        friendliness = 0.9,
        caution = 0.6
    },
    behavior = "wander_observe",
    walkSpeed = 100,
    perceptionRadius = 650
})

-- Serverové API (příklad)
local ent, err = AdavaAI.NPC.Spawn("adava_kleiner", position, angle)
```

Požadované schopnosti API:

- `Register(id, definition)` — odmítnutí neplatného/duplicitního ID s jasnou chybou; definice se validuje.
- `GetDefinition(id)` a `ListDefinitions()` — čtení registrovaných typů.
- `Spawn(id, pos, ang)` — pouze na serveru, kontrola argumentů a spawn práv; vrací entitu nebo chybu.
- `GetInstance(entity)` — přístup k řízenému NPC, pokud je validní.
- `RegisterAction(id, handler)` a `RegisterBehavior(id, handler)` — rozšíření pro další addony, bez možnosti libovolného vzdáleného spouštění kódu.
- Události/hooky pro `OnNPCSpawned`, `OnNPCRemoved`, `OnNPCStateChanged`, `OnActionStarted`, `OnActionFinished` (nebo ekvivalent).
- Jasně zdokumentované rozdíly mezi shared a server-only API, verzování API a zacházení s chybami.

Návrh odděluje **definici NPC** (data/konfigurace) od **instance** (stav konkrétní entity). Neumožňuj, aby si addony přímo přepisovaly interní tabulky frameworku.

## 4. Loader a kompatibilita

- Použij `AddCSLuaFile` pro soubory klienta/shared, `include` ve správném realmu a jednoznačné pořadí závislostí.
- Inicializace musí být idempotentní (žádné duplicitní hooky, timery a registrace při reloadu).
- Při vypnutí či odstranění NPC bezpečně uvolni timery, cesty, transportní požadavky a další zdroje.
- Při chybě jedné NPC nesmí spadnout celý framework; loguj identifikátor entity a kontext.
- Framework může běžet na dedikovaném i listen serveru. Server rozhoduje o AI; klient pouze vykresluje potřebné informace.
- Volitelný LuaSocket detekuj bezpečně na serveru, zpracuj selhání `require`, nespoléhej na přítomnost klientských DLL.

## 5. Offline chování MVP

Implementuj stavový automat nebo jednoduchý utility-based planner:

```text
IDLE → LOOK_AROUND → WANDER → OBSERVE_PLAYER → IDLE
                    ↘ RECOVER_PATH ↗
```

- NPC se pohybuje přes GMod NextBot locomotion a PathFollower, ne teleportováním.
- Zkontroluj dostupnost navmeshe; pokud chybí, zobraz diagnostiku a NPC bezpečně přejde do idle místo chybování.
- Pohyb a plánování neblokují server; omez četnost drahých výpočtů.
- NPC nezískává znalost o objektech skrz zdi bez validace viditelnosti.
- NPC má nastavitelné vzdálenosti, cooldowny a rychlost. Nezasekává se v nekonečné smyčce při chybě cesty.
- Animace vycházejí ze schopností modelu; pro Kleinera stačí běžné idle/walk/gesto, IK zatím jen připravené rozhraní.
- LLM ani AI bridge nejsou pro tento krok potřeba.

## 6. Budoucí AI systémy (rozhraní nyní, implementace později)

### Osobnost a autonomie

Konfigurovatelné vlastnosti, potřeby a cíle. „Svobodná vůle“ je simulované nezávislé rozhodování v mezích pravidel hry, nikoli vědomí. NPC nemusí poslouchat každého hráče.

### Paměť a vztahy

Krátkodobé události a dlouhodobá perzistence podle stabilního ID NPC; vztahy NPC↔hráč a NPC↔NPC. Verze dat a migrace; žádné ukládání na každém ticku.

### Akce a fyzické interakce

Validované akce `move_to`, `look_at`, `speak`, `pick_up`, `drop`, `use` atd. V pozdější etapě ruce, kosti, IK, manipulace s prop entitami a kontrola dosahu/hmotnosti. Neumožňuj AI obejít oprávnění nebo spouštět libovolný Lua kód.

### LLM a transport

Serverový LuaSocket ↔ volitelný externí bridge (preferovaně C++/CMake) ↔ Ollama jako výchozí backend; další adaptéry později. Definuj verzovaný protokol s ID požadavků, timeouty, limity, validací JSON a whitelistem akcí. Síťová komunikace nesmí blokovat hlavní GMod thread. Bez bridge se NPC dál chová autonomně v offline režimu.

## 7. Implementační etapy

### Etapa 0 — průzkum a kostra

- Prozkoumat repozitář, původní kód a konvence.
- Vytvořit dva oddělené addony a README/INSTALL.
- Vytvořit core loader s kontrolou realmů a pořadí načítání.
- Dodat jednoduchý příkaz/diagnostiku potvrzující, že core běží.

**Hotovo, když:** samotný core lze instalovat bez demo addonu, nehlásí Lua chyby a API je dostupné.

### Etapa 1 — veřejné API a NextBot základ

- Registr, validace, spawn, instance, životní cyklus, hooky.
- Základní NextBot controller a lokální plánování.
- Rozšířitelný registr chování a akcí.

**Hotovo, když:** druhý addon může zaregistrovat NPC bez zásahu do core.

### Etapa 2 — demo Dr. Kleiner

- Samostatný addon `adava_ai_kleiner_demo`.
- Spawn přes menu / bezpečný testovací příkaz.
- Model Kleinera, idle, rozhlížení, procházení po navmeshi, reakce na hráče.
- Diagnostika při chybějícím core či navmeshi.

**Hotovo, když:** lze spawnout Kleinera, který se sám pohybuje, vnímá hráče a nespadne při selhání navigace.

### Etapa 3 — stabilizace API

- Dokument `API.md` s ukázkou vytvoření druhého typu NPC v jiném addonu.
- Konfigurace, debug overlay/logy, testy více NPC, cleanup a reload.
- Ověření dedikovaného serveru a multiplayeru, pokud je dostupné prostředí.

### Etapa 4 — volitelný bridge

- Server-only LuaSocket adaptér a asynchronní komunikace.
- Bridge a lokální Ollama, výměna strukturovaných záměrů.
- Fallback při odpojení; žádný pád nebo freeze serveru.

### Etapa 5 — pokročilé NPC

- Osobnosti, dlouhodobá paměť, sociální interakce, gesta a IK.
- Rozšířené fyzikální akce a interakce s předměty.
- Výkonnostní rozpočty a perzistence.

**Priorita:** Codex má teď dokončit etapy **0–2**, nikoli předčasně implementovat všechny budoucí systémy.

## 8. Testovací checklist

- [ ] Core addon běží sám bez ukázkového addonu.
- [ ] Demo bez core nespadne a oznámí chybějící závislost.
- [ ] Demo registruje Kleinera výhradně přes veřejné API.
- [ ] Kleinera lze spawnout ve hře a používá `models/kleiner.mdl`.
- [ ] Na mapě s navmeshem chodí, zastavuje se a reaguje na hráče.
- [ ] Na mapě bez navmeshe nepadá ani netočí nekonečné chybové hlášky.
- [ ] Dvě a více NPC fungují nezávisle a bez zbytečných výpočtů každý tick.
- [ ] Smazání NPC uvolní zdroje; reload nezduplikuje hooky.
- [ ] Bez LuaSocket/Ollamy funguje offline chování.
- [ ] Existuje dokumentace API, instalace obou addonů a způsobu přidání nového NPC.

## 9. Výstup, který má Codex odevzdat

1. Zdrojové kódy dvou samostatných addonů připravené k instalaci do GModu.
2. `README.md`, `docs/INSTALL.md`, `docs/API.md` a stručný seznam změn.
3. Konkrétní postup testování v GModu a potřebné příkazy (jen skutečně implementované).
4. Přehled hotových funkcí, známých omezení a následujících kroků.

**Zásadní pravidlo:** `adava_ai_core` je **platforma pro libovolné AI NPC**, nikoli „addon s Kleinerem“. Kleiner je jen první referenční implementace v **druhém addonu**.
