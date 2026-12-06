# Spuštění Team Run Challenge na iPhonu (HealthKit)

Návod pro sestavení na Macu s bezplatným Apple ID.

## 0. Apple ID (Apple Account)
Pro podepsání aplikace stačí obyčejné bezplatné Apple ID. Do placeného
Apple Developer Programu se registrovat **nemusíte**.

- **Máte iPhone?** Pak už Apple ID nejspíš máte: je to účet, kterým jste přihlášeni
  v Nastavení (vaše jméno úplně nahoře). Použijte ho.
- **Nemáte ho?** Založte si ho zdarma:
  - na iPhonu: Nastavení → Přihlásit se k iPhonu → Nemáte účet? (nebo podobně
    pojmenovaná volba), nebo
  - na webu https://account.apple.com → Vytvořit Apple účet.
- Účet musí mít zapnuté **dvoufázové ověření**, jinak Xcode přihlášení odmítne.
  Na iPhonu: Nastavení → vaše jméno → Přihlášení a zabezpečení.

Apple od roku 2024 místo „Apple ID“ píše „Apple Account / Apple účet“. Je to totéž.

## 1. Příprava Macu (jednorázově)
1. Nainstalujte **Xcode** z App Store a jednou ho spusťte (doinstaluje komponenty).
2. Nainstalujte **Flutter SDK**: https://docs.flutter.dev/get-started/install/macos
3. V Terminálu spusťte `flutter doctor` a opravte, co hlásí v sekci Xcode
   (případně i CocoaPods, pokud ho bude vyžadovat).

## 2. Příprava projektu
```bash
cd team_run_challenge
flutter pub get
open ios/Runner.xcworkspace
```

## 3. Podepsání v Xcode (jednorázově)
1. Xcode → Settings → Accounts → přidejte své Apple ID.
2. Vlevo vyberte projekt **Runner** → target **Runner** → záložka **Signing & Capabilities**.
3. Zapněte **Automatically manage signing** a jako **Team** vyberte své jméno (Personal Team).
4. **Bundle Identifier** změňte z `com.example.teamRunChallenge` na vlastní unikátní,
   např. `cz.vasejmeno.teamrunchallenge`.
5. Zkontrolujte, že v seznamu capabilities je **HealthKit**. Pokud chybí,
   přidejte ho tlačítkem **+ Capability** → HealthKit.

## 4. iPhone (jednorázově)
1. Připojte iPhone kabelem a potvrďte „Důvěřovat tomuto počítači“.
2. Zapněte **Režim vývojáře**: Nastavení → Soukromí a zabezpečení → Režim vývojáře
   (iPhone se restartuje). Volba se objeví až po prvním pokusu o spuštění z Xcode.

## 5. Spuštění
```bash
flutter run --release
```
(nebo v Xcode vybrat iPhone a stisknout ▶︎ Run).

Při prvním spuštění může iPhone hlásit nedůvěryhodného vývojáře:
Nastavení → Obecné → VPN a správa zařízení → vaše Apple ID → Důvěřovat.

Po přihlášení aplikace požádá o přístup ke Zdraví. Povolte **Tréninky**
a **Vzdálenost chůze a běhu**.

## 6. Každých 7 dní
S bezplatným Apple ID podpis vyprší po 7 dnech a aplikace se přestane spouštět.
Stačí iPhone znovu připojit a zopakovat krok 5. Data ve Zdraví ani v aplikaci se neztratí.

## 7. Prodlužování platnosti přes Wi-Fi (volitelné)

### Varianta A: Xcode bez kabelu (ruční, ale jednoduché)
1. Jednou připojte iPhone kabelem.
2. V Xcode: Window → Devices and Simulators → vyberte iPhone → zaškrtněte
   **Connect via network**.
3. Příště stačí, aby byl iPhone i Mac na stejné Wi-Fi: v Xcode vyberte iPhone
   (vedle něj je ikona sítě) a dejte Run. Kabel už není potřeba.

### Varianta B: AltStore (automatická obnova)
AltStore obnovuje podpis sám na pozadí, když je iPhone na stejné Wi-Fi jako Mac
se spuštěným AltServerem. Používá stejné bezplatné Apple ID.

> ⚠️ **Neověřeno:** Není jisté, že HealthKit v aplikaci nainstalované přes AltStore
> bude fungovat. Nejdřív rozjeďte aplikaci přes Xcode (kroky 1–5) a teprve potom
> AltStore vyzkoušejte. Když synchronizace přestane najít běhy, vraťte se k Xcode.

**Instalace AltStore (jednorázově)** podle oficiálního návodu https://faq.altstore.io:
1. Stáhněte **AltServer pro macOS** z https://altstore.io (vyžaduje macOS 11 a novější),
   přesuňte ho do Aplikací a spusťte. Objeví se jako ikona v horní liště.
2. Připojte iPhone kabelem, odemkněte ho a potvrďte důvěru počítači.
3. Ve Finderu vyberte iPhone a zapněte **Zobrazovat tento iPhone při připojení k Wi-Fi**.
4. Klikněte na ikonu AltServeru → **Install AltStore** → vyberte iPhone
   a zadejte své Apple ID.
5. Pokud AltServer ohlásí „Install Mail Plug-in…“, nainstalujte ho z menu AltServeru,
   restartujte aplikaci Mail a v Mail → Nastavení → Spravovat moduly zapněte
   `AltPlugin.mailbundle`. Pak instalaci AltStore zopakujte.
6. Na iPhonu: Nastavení → Obecné → VPN a správa zařízení → vaše Apple ID → Důvěřovat.
7. V AltServeru zapněte **Launch at Login**, aby po restartu Macu běžel sám.

**Vytvoření .ipa z projektu** (v Terminálu, ve složce projektu):
```bash
flutter build ios --release
cd build/ios/iphoneos
mkdir -p Payload && cp -R Runner.app Payload/
zip -r TeamRunChallenge.ipa Payload
```
Soubor `TeamRunChallenge.ipa` pošlete do iPhonu (AirDrop nebo iCloud Drive).

**Instalace aplikace:** v AltStore na iPhonu otevřete **My Apps → +** a vyberte
`TeamRunChallenge.ipa`. Pokud máte aplikaci nainstalovanou z Xcode, předem ji smažte,
aby se dvě verze nepletly.

**Jak obnova funguje:**
- AltStore se na pozadí sám pokouší obnovit podpis, když je iPhone na stejné Wi-Fi
  jako Mac se spuštěným AltServerem. Mac musí být zapnutý (ne uspaný).
- Ručně jde obnovit v AltStore → My Apps → **Refresh All**.
- Firemní, školní nebo veřejné Wi-Fi to může blokovat. Funguje domácí síť.
- S bezplatným Apple ID mohou být aktivní nejvýš **3 aplikace** a AltStore sám
  zabírá jednu.

## Když něco nefunguje
Pošlete celé chybové hlášení z Terminálu nebo Xcode (nejlépe jako text, ne fotku).
Při problému se synchronizací pošlete i řádky z logu, které obsahují `HealthKitBridge`
nebo `Health sync`.
