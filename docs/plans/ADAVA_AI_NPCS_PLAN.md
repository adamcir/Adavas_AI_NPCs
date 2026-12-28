# Adava's AI NPCs --- implementační plán pro Codex

**Projekt:** Garry's Mod addon s autonomními AI NPC\
**Stav:** návrh; LuaSocket pro Windows x64 je podle autora sestavený a
připravený\
**Cíl:** realisticky působící NextBot NPC s vlastními cíli, osobností,
pamětí, vztahy, konverzací a fyzickou interakcí se světem.

> **Instrukce pro Codex:** Nejprve prozkoumej existující repozitář,
> strukturu addonu a případný původní Mario AI NPC kód. Nic nepřepisuj
> bez analýzy. Postupuj po etapách, každou etapu implementuj, otestuj a
> zdokumentuj. Neprohlašuj funkci za hotovou bez ověření. Pokud není
> repozitář otevřený nebo chybí podklady, vyžádej si je.

## 1. Hlavní principy

-   **Autonomie:** NPC se rozhoduje i bez příkazů hráče; „svobodná vůle"
    znamená simulovanou autonomii, nikoli vědomí.
-   **Oddělení odpovědností:** GMod/Lua zajišťuje senzory, navigaci,
    animace, fyziku a bezpečné vykonávání akcí. Externí AI služba
    zajišťuje vyšší plánování, dialog a dlouhodobou paměť.
-   **LLM není fyzikální ovladač:** Jazykový model vrací strukturované
    záměry, nikoli přímé příkazy ke změnám libovolných entit či kostí
    každým snímkem.
-   **Nezávislost na backendu:** Výchozí lokální Ollama; rozhraní
    připravené pro další backendy (např. OpenAI API nebo AdamAI), bez
    povinného cloudového účtu.
-   **Bezpečnost:** Model nikdy nesmí spouštět libovolný Lua kód, shell
    příkazy nebo číst soubory mimo vymezená data NPC. Každá akce je
    validována serverovou Lua vrstvou.
-   **Výkon:** Rozhodování asynchronní, omezená frekvence aktualizací,
    timeouty, fronty, rozpočty a fallback bez AI serveru.
-   **Multiplayer:** Autoritativní logika NPC běží na GMod serveru;
    klienti pouze zobrazují stav a animace.

## 2. Cílová architektura

``` text
Garry's Mod server (Lua)
  ├─ NPC NextBot entity
  ├─ Perception: viditelnost, zvuky, blízké entity, události
  ├─ Locomotion: PathFollower, vyhýbání překážkám
  ├─ Action executor: validované akce a jejich průběh
  ├─ Animation: pohled, gesta, ruce/IK podle možností modelu
  ├─ Social: identita, vztahy a události mezi NPC
  └─ Transport: LuaSocket ↔ lokální AI bridge
                           │
                           ▼
                  AI bridge (preferovaně C++)
                    ├─ neblokující síťová komunikace
                    ├─ plánování a výběr akcí
                    ├─ paměť a persistence
                    ├─ adaptér Ollama
                    └─ rozhraní dalších LLM backendů
                           │
                           ▼
                    Lokální Ollama / jiné LLM
```

**Poznámka:** Před zavedením C++ bridge vyhodnoť, zda není pro MVP
jednodušší malá samostatná služba; pokud je C++ požadované, použij
C++17/20 a CMake. Samotný addon nesmí záviset na konkrétním jazyku
bridge.

## 3. Navržené rozložení repozitáře

``` text
adavas-ai-npcs/
├── addon/
│   └── lua/
│       ├── autorun/server/adava_ai_init.lua
│       ├── autorun/client/adava_ai_client.lua
│       ├── entities/nb_adava_ai/       # skutečné názvy dle konvencí GMod
│       └── adava_ai/
│           ├── config.lua
│           ├── transport.lua
│           ├── perception.lua
│           ├── planner.lua
│           ├── actions.lua
│           ├── memory.lua
│           ├── social.lua
│           ├── animation.lua
│           └── debug.lua
├── bridge/
│   ├── CMakeLists.txt
│   ├── src/
│   └── tests/
├── docs/
│   ├── protocol.md
│   ├── architecture.md
│   └── testing.md
└── README.md
```

Struktura je orientační: pokud už projekt existuje, respektuj jeho
rozložení a nepřesouvej soubory bez důvodu.

## 4. Síťový protokol

-   Pro MVP použij **TCP přes LuaSocket** na `127.0.0.1`, nikoli
    blokující HTTP volání uvnitř herního ticku.
-   Zprávy: **JSON s 4bajtovým big-endian prefixem délky** (nebo jiný
    jednoznačně zdokumentovaný framing). TCP není protokol jednotlivých
    zpráv; implementuj bufferování a částečné čtení/zápis.
-   Povinná pole: `protocol_version`, `request_id`, `npc_id`, `type`,
    `timestamp`, `payload`.
-   Typy: `hello`, `perception`, `decision_request`,
    `decision_response`, `action_result`, `dialogue`, `heartbeat`,
    `error`.
-   Validace: maximální délka zprávy, schéma JSON, whitelist akcí,
    rozsahy souřadnic, platnost entity, timeout a ochrana před
    zastaralou odpovědí.
-   Výpadek bridge nesmí zamrazit server. Implementuj reconnect s
    backoffem a lokální jednoduché chování NPC.
-   Pokud se bridge bude někdy vystavovat mimo localhost, přidej
    autentizaci a explicitní konfiguraci; **výchozí stav pouze
    localhost**.

### Ukázka rozhodnutí (orientační schéma)

``` json
{
  "protocol_version": 1,
  "request_id": "req-123",
  "npc_id": "npc-7",
  "type": "decision_response",
  "timestamp": 0,
  "payload": {
    "action": "move_to",
    "arguments": { "target_position": [120, 45, 0] },
    "reason": "Chci se podívat ke stolu",
    "priority": 0.6
  }
}
```

`reason` je volitelný text pro debug, ne důkaz skutečného vnitřního
uvažování. Pozice musí být ověřena vůči hernímu světu a dosažitelnosti.

## 5. NPC --- stav a rozhodování

Každé NPC má stabilní identitu a stav:

-   `npc_id`, jméno, model, hlas (pozdější etapa), charakterové rysy a
    preference.
-   Aktuální cíl, podcíle, frontu akcí, stav vykonávání a poslední
    známou polohu.
-   Potřeby jako zvědavost, sociální kontakt, odpočinek či bezpečí
    (simulované veličiny).
-   Krátkodobou paměť událostí a dlouhodobé shrnutí.
-   Vztahy s hráči i dalšími NPC (známost, důvěra, sympatie; číselné
    hodnoty s omezením rozsahu).

**Rozhodovací smyčka:** vnímání → aktualizace stavu → vyhodnocení
priorit → výběr cíle → plán akcí → vykonání → vyhodnocení výsledku →
paměť. Nevyžaduj LLM pro každé rozhodnutí: rutinní akce obstará lokální
utility AI / stavový automat, LLM pro vyšší plánování a dialog.

## 6. Vnímání a paměť

**Vnímání:** omezený radius, zorné pole, `util.TraceLine` pro
viditelnost, seznam blízkých entit, hráči/NPC, události (zvuk,
poškození, manipulace). NPC nesmí „vědět" o objektech, které nemohlo
vnímat, pokud informaci nezískalo pamětí nebo rozhovorem.

**Paměť:** 1. Pracovní: poslední pozorování a probíhající akce. 2.
Epizodická: časově označené události s omezeným počtem záznamů. 3.
Dlouhodobá: shrnutí zkušeností, vztahy, známé lokace a preference.

Ukládej mimo herní tick, s verzovaným formátem, bezpečnými názvy souborů
a možností resetu. Zabraň nekontrolovanému růstu dat. Pro MVP stačí JSON
soubory; později lze zvážit SQLite v bridge.

## 7. Navigace a fyzické akce

### Minimální whitelist akcí

`idle`, `look_at`, `move_to`, `follow_entity`, `say`, `gesture`,
`inspect_entity`, `pickup_entity`, `carry_entity`, `drop_entity`,
`place_entity`.

Každá akce musí mít: - předpoklady (existence entity, vzdálenost,
oprávnění, fyzikální vhodnost), - časový limit a možnost přerušení, -
výsledek `success` / `failed` / `cancelled` s důvodem, - ochranu proti
zaseknutí a spamování.

**Manipulace:** nejprve prototyp pro malé fyzikální objekty; validuj
hmotnost, vzdálenost, kolize a vlastnictví. Přenášení řeš bezpečným
herním mechanismem, ne teleportací každým snímkem bez fyzikální
kontroly. NPC nesmí manipulovat s hráči ani s chráněnými entitami bez
explicitních pravidel.

## 8. Animace, ruce a IK

-   Začni existujícími animacemi modelu: chůze, idle, otočení hlavy,
    gesta.
-   Ověř kompatibilitu kostí konkrétního modelu; ne každý model
    podporuje stejný skeleton.
-   Poté přidej procedural aiming a jednoduché dosažení rukou k cíli
    (bone manipulation / IK), s omezením kloubů a plynulými přechody.
-   Fyzické uchopení objektu a vizuální animace ruky jsou **dvě oddělené
    vrstvy**, které musí být synchronizované.
-   Při chybějících kostech se použije fallback animace; žádné Lua chyby
    ani deformace modelu.

## 9. Sociální systém a dialog

-   NPC rozlišuje jednotlivé hráče a NPC podle stabilních ID.
-   Události mezi NPC mění vztahy; změny jsou postupné a omezené.
-   Dialog respektuje vzdálenost, kontext, osobnost a předchozí
    konverzaci.
-   Omez simultánní dialogy a smyčky NPC↔NPC, aby nezahltily LLM.
-   Volitelná možnost přerušit rozhovor a přejít na důležitější událost.
-   Textový chat je MVP; TTS/STT jsou až následné funkce.

## 10. Konfigurace a ladění

Zajisti serverové ConVars nebo konfigurační soubor pro:

-   adresu a port bridge (výchozí localhost),
-   backend (`ollama`, později další), název modelu a timeout,
-   max. počet NPC a současných AI požadavků,
-   interval percepce, plánování a aktualizací,
-   vzdálenosti vnímání, limit paměti,
-   povolení manipulace s objekty,
-   debug logy a zobrazení aktuálního cíle nad NPC.

Logy mají uvádět `npc_id`, `request_id`, latenci, typ akce a chyby.
Nepiš do logů API klíče.

## 11. Etapy implementace a kritéria dokončení

### Etapa 0 --- Audit repozitáře

-   Projdi existující Lua addon, případný Mario AI NPC prototyp a
    použité modely.
-   Ověř načtení `gmsv_socket.core_win64.dll` v serverové Lua části
    GModu a dokumentuj přesný způsob `require` dle modulu.
-   Zkontroluj, zda se na serveru používá skutečně 64bitový GMod.
-   Výstup: stručná architektura, seznam nalezených problémů a plán
    změn.

**Hotovo, když:** addon se načte bez chyb a existuje ověřený jednoduchý
test socketu.

### Etapa 1 --- Fungující NextBot bez LLM

-   Spawn NPC, základní idle/wander, PathFollower, detekce zaseknutí.
-   Jednoduché vnímání hráče a objektu, lokální stavový automat.
-   Debug příkazy a logy.

**Hotovo, když:** NPC samostatně chodí a nezamrzá při neexistující
cestě.

### Etapa 2 --- LuaSocket ↔ bridge ↔ Ollama

-   Nezablokovaná TCP komunikace a JSON protokol.
-   Bridge přijme pozorování, zavolá backend a vrátí validovaný záměr.
-   Timeouty, reconnect, fallback; otestuj výpadek bridge i Ollamy.

**Hotovo, když:** NPC reaguje na externí rozhodnutí a GMod běží plynule
i při odpojeném AI serveru.

### Etapa 3 --- Osobnost, cíle a paměť

-   Stabilní ID, osobnost, potřeby a utility scoring.
-   Pracovní a dlouhodobá paměť s uložením/obnovením.
-   LLM používá jen relevantní, velikostně omezený kontext.

**Hotovo, když:** po restartu zůstane identita a vybrané vzpomínky
zachované.

### Etapa 4 --- Vztahy a rozhovory

-   Rozpoznání jednotlivých hráčů/NPC.
-   Dialog a vztahové události; limity konverzací.

**Hotovo, když:** dvě NPC vedou omezený, smysluplně ukončitelný rozhovor
a zapamatují si interakci.

### Etapa 5 --- Manipulace a animace

-   Uchopení, přenesení, položení bezpečných propů.
-   Look-at, gesta, ruce a IK dle podporovaných modelů.

**Hotovo, když:** NPC zvládne zvednout a položit testovací předmět bez
nekontrolovaných fyzikálních efektů.

### Etapa 6 --- Stabilizace a vydání alpha

-   Multiplayer, stresový test s více NPC, profilování CPU/latence.
-   Dokumentace instalace, konfigurace, limitů a závislostí.
-   Zpracování chyb, cleanup entit, vypnutí AI a reset paměti.

**Hotovo, když:** addon funguje i při chybách externích služeb, má
reprodukovatelný build a základní testovací scénáře.

## 12. Testovací scénáře

1.  NPC se spawnne a prochází mapu s navmeshem.
2.  NPC nezamrzne, když cesta není dostupná.
3.  Odpojení bridge během akce nezastaví server.
4.  Neplatný JSON, obří zpráva nebo neznámá akce se bezpečně odmítne.
5.  NPC si zapamatuje hráče po restartu serveru.
6.  Dvě NPC spolu komunikují, ale nevytvoří nekonečnou konverzační
    smyčku.
7.  NPC odmítne manipulovat s příliš těžkým nebo zakázaným objektem.
8.  Model bez potřebných kostí funguje bez chyb animace.
9.  Více NPC současně nezpůsobí nekontrolovaný počet LLM požadavků.
10. Restart mapy a odstranění NPC korektně ukončí timery, sockety a
    běžící úlohy.

## 13. Pracovní pravidla pro Codex

1.  **Začni etapou 0 a 1.** Neimplementuj všechny systémy najednou.
2.  Před změnou popiš, které soubory upravíš a proč.
3.  Používej idiomatické GMod Lua API a ověř kompatibilitu s NextBot,
    LuaSocket a Windows x64.
4.  Po každé etapě uveď seznam změněných souborů, způsob spuštění a
    konkrétní testy.
5.  Udržuj rozhraní mezi Lua a bridge verzované a dokumentované.
6.  Nevytvářej falešné „AI" funkce, které pouze vrací napevno připravené
    výsledky, aniž by byly označené jako dočasný mock.
7.  Nepřidávej placené služby jako povinnou závislost.
8.  Pokud je nutné rozhodnutí autora (výběr modelu NPC, umístění
    projektu, licence, model Ollama), polož konkrétní otázku.

## 14. První úkol pro Codex

> Prozkoumej aktuální repozitář Adava's AI NPCs (a případný starší Mario
> AI NPC prototyp). Zjisti skutečnou strukturu, používané GMod API a
> stav LuaSocket integrace. Pak implementuj **Etapu 1**: spawnovatelný
> NextBot s autonomním pohybem, vnímáním okolních hráčů/objektů,
> bezpečným stavovým automatem a debug výpisem. Připrav rozhraní pro
> budoucí bridge, ale zatím nepřidávej LLM závislost. Otestuj základní
> scénáře a napiš, co je hotové a co zbývá.
