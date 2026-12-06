# Spuštění Team Run Challenge na iPhonu (HealthKit)

Návod pro **úplně nepřipravený Mac**, ke kterému se připojujete přes **Chrome Remote
Desktop**. Aplikace se podepíše bezplatným Apple ID, placený Apple Developer Program
není potřeba.

Postup v kostce: Apple ID → nástroje na Macu → stažení projektu z GitHubu →
podepsání v Xcode → spojení s iPhonem → spuštění.

## 0. Co budete potřebovat
- **Mac** s co nejnovějším macOS a aspoň **40 GB volného místa** (Xcode je velký).
- **iPhone** a k němu **USB kabel**. iPhone musí být fyzicky u Macu, nebo aspoň
  na stejné Wi-Fi (viz krok 7).
- **Apple ID** (krok 2) a **účet na GitHubu**, kde je projekt uložený.
- Heslo k uživatelskému účtu na Macu (bude potřeba při instalacích).
- Počítejte zhruba s 1–2 hodinami, většinu času zabere stahování Xcode.

## 1. Práce přes vzdálenou plochu
- **Kopírování příkazů:** Chrome Remote Desktop umí sdílet schránku. Když se Chrome
  zeptá na přístup ke schránce, povolte ho. Příkaz zkopírujete ve Windows z tohoto
  návodu a v Terminálu na Macu ho vložíte **pravým tlačítkem myši → Vložit** nebo
  přes menu **Úpravy → Vložit**. Zkratky s klávesou ⌘ (Cmd) mohou přes vzdálenou
  plochu kolidovat se zkratkami Windows, menu funguje vždy.
- **Terminál** najdete v Aplikace → Utility → Terminál, nebo přes Spotlight
  (lupa vpravo nahoře, napište „Terminál“).
- **Heslo v Terminálu:** když příkaz chce heslo (`Password:`), píšete naslepo.
  Znaky se nezobrazují, to je v pořádku. Pak Enter.
- **Mac se nesmí uspat**, jinak spojení spadne:
  - stolní Mac: Nastavení systému → Energie → zapněte
    **Zabránit automatickému uspání, když je displej vypnutý**,
  - MacBook: Nastavení systému → Baterie → Volby → totéž pro provoz na napájení.
    MacBook nechte připojený k nabíječce a s otevřeným víkem.
- **Restart Macu** (např. po aktualizaci macOS) spojení přeruší. Restartujte jen
  tehdy, když víte, že se k Macu znovu připojíte, nebo když je u něj někdo,
  kdo se za vás přihlásí.
- **Ověřovací kódy Apple ID** chodí na iPhone, mějte ho po ruce.

## 2. Apple ID (Apple Account)
Pro podepsání aplikace stačí obyčejné bezplatné Apple ID.

- **Máte iPhone?** Pak už Apple ID nejspíš máte: je to účet, kterým jste přihlášeni
  v Nastavení (vaše jméno úplně nahoře). Použijte ho.
- **Nemáte ho?** Založte si ho zdarma na https://account.apple.com → Vytvořit Apple účet.
- Účet musí mít zapnuté **dvoufázové ověření**, jinak Xcode přihlášení odmítne.
  Na iPhonu: Nastavení → vaše jméno → Přihlášení a zabezpečení.

Apple od roku 2024 místo „Apple ID“ píše „Apple Account / Apple účet“. Je to totéž.

## 3. Příprava Macu (jednorázově)

### 3.1 Zjistěte typ procesoru
Menu  (vlevo nahoře) → **O tomto Macu**:
- **Čip Apple M1/M2/M3/…** = Apple Silicon,
- **Procesor Intel** = Intel.

Některé kroky níže se pro tyto dva typy liší.

### 3.2 Aktualizace macOS
Nastavení systému → Obecné → Aktualizace softwaru. Nejnovější Xcode vyžaduje
nový macOS a nový Xcode je zase potřeba pro nový iOS v iPhonu. Pokud aktualizace
vyžaduje restart, viz upozornění v kroku 1.

### 3.3 Xcode
1. Otevřete **App Store**, přihlaste se svým Apple ID, vyhledejte **Xcode**
   a nainstalujte ho. Stahování trvá dlouho (desítky minut až hodiny).
   Pokud App Store hlásí, že Xcode nejde nainstalovat, je macOS příliš starý
   (vraťte se ke kroku 3.2).
2. Spusťte Xcode, odsouhlaste licenci a nechte ho doinstalovat komponenty.
   Když se zeptá na platformy, zaškrtněte **iOS**. Pokud se nezeptá:
   Xcode → Settings → Components → u **iOS** klikněte na Get.
3. Xcode zavřete a v Terminálu spusťte (zadáte heslo k Macu):
   ```bash
   sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   ```

### 3.4 Rosetta (jen Apple Silicon)
```bash
sudo softwareupdate --install-rosetta --agree-to-license
```

### 3.5 Homebrew (instalátor nástrojů)
1. V Terminálu spusťte:
   ```bash
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   ```
   Zadejte heslo k Macu a potvrďte Enterem.
2. **Jen Apple Silicon:** po dokončení instalátor vypíše „Next steps“. Proveďte je,
   případně rovnou spusťte:
   ```bash
   echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
   eval "$(/opt/homebrew/bin/brew shellenv)"
   ```
3. Kontrola: `brew --version` vypíše číslo verze.

### 3.6 GitHub CLI a CocoaPods
```bash
brew install gh cocoapods
```
- `gh` slouží ke stažení projektu z GitHubu (funguje i pro soukromý repozitář).
- CocoaPods potřebuje Flutter pro iOS pluginy.

### 3.7 Flutter SDK
```bash
mkdir -p ~/development
git clone https://github.com/flutter/flutter.git -b stable ~/development/flutter
echo 'export PATH="$HOME/development/flutter/bin:$PATH"' >> ~/.zprofile
source ~/.zprofile
flutter --version
```
První `flutter --version` chvíli stahuje další součásti. Na konci vypíše verzi Flutteru.

## 4. Stažení projektu z GitHubu (jednorázově)
1. Přihlaste se ke GitHubu:
   ```bash
   gh auth login
   ```
   Odpovědi na otázky: **GitHub.com** → **HTTPS** → **Yes** (authenticate Git) →
   **Login with a web browser**. Terminál ukáže jednorázový kód. Stiskněte Enter,
   na Macu se otevře prohlížeč, přihlaste se ke GitHubu a kód zadejte.
2. Stáhněte projekt:
   ```bash
   gh repo clone xmkrejc33/team_run_challenge ~/development/team_run_challenge
   ```

## 5. Příprava projektu
```bash
cd ~/development/team_run_challenge
flutter pub get
flutter build ios --config-only
flutter doctor
```
- `flutter doctor` musí mít zelenou fajfku u **Xcode**. Pokud tam hlásí chybu,
  postupujte podle jeho rady.
- Chyby u **Android toolchain**, **Android Studio** nebo **Chrome** ignorujte,
  pro iPhone nejsou potřeba.

Pak otevřete projekt v Xcode:
```bash
open ios/Runner.xcworkspace
```

## 6. Podepsání v Xcode (jednorázově)
1. Xcode → Settings → Accounts → **+** → Apple Account → přihlaste se svým Apple ID.
2. Vlevo vyberte projekt **Runner** → target **Runner** → záložka **Signing & Capabilities**.
3. Zapněte **Automatically manage signing** a jako **Team** vyberte své jméno (Personal Team).
4. Zkontrolujte, že **Bundle Identifier** je `cz.xmkrejc33.teamrunchallenge`
   (je už nastavený v projektu). Neměňte ho: bezplatné Apple ID povoluje jen několik
   nových identifikátorů za týden. Jen pokud Xcode hlásí, že identifikátor je
   obsazený, přidejte na konec např. `2`.
5. Zkontrolujte, že v seznamu capabilities je **HealthKit**. Pokud chybí,
   přidejte ho tlačítkem **+ Capability** → HealthKit.

## 7. Spojení s iPhonem (jednorázově)
iPhone potřebuje fyzickou obsluhu, takže ho mějte v ruce.

**Varianta A: kabelem (nejspolehlivější).** Pokud jste u Macu jen přes vzdálenou
plochu, musí iPhone připojit někdo, kdo je u Macu.
1. Připojte iPhone kabelem k Macu a odemkněte ho.
2. Na iPhonu potvrďte **Důvěřovat tomuto počítači** a zadejte kód iPhonu.
3. Na Macu se může objevit dotaz **Povolit připojení příslušenství?** Potvrďte ho
   přes vzdálenou plochu.

**Varianta B: přes Wi-Fi bez kabelu.** Vyžaduje iOS 17 a novější a iPhone na stejné
Wi-Fi jako Mac. Pokud nefunguje, použijte variantu A.
1. iPhone odemkněte a nechte na stejné Wi-Fi jako Mac.
2. V Xcode: Window → Devices and Simulators. iPhone by se měl objevit v seznamu vlevo.
3. Klikněte na **Pair** a postupujte podle pokynů na iPhonu a v Xcode.

**Režim vývojáře** (u obou variant): Nastavení → Soukromí a zabezpečení →
Režim vývojáře → zapnout (iPhone se restartuje a po restartu volbu potvrďte).
Volba se v Nastavení objeví až po spojení s Xcode nebo po prvním pokusu o spuštění.

## 8. Spuštění
V Terminálu ve složce projektu:
```bash
cd ~/development/team_run_challenge
flutter devices
flutter run --release
```
`flutter devices` musí iPhone vypsat. Pokud vidí víc zařízení, vyberte iPhone
přes `flutter run --release -d <id iPhonu>`. Případně v Xcode vyberte nahoře
iPhone a stiskněte ▶︎ Run.

První sestavení trvá několik minut.

Při prvním spuštění může iPhone hlásit nedůvěryhodného vývojáře:
Nastavení → Obecné → VPN a správa zařízení → vaše Apple ID → Důvěřovat.

Po přihlášení aplikace požádá o přístup ke Zdraví. Povolte **Tréninky**
a **Vzdálenost chůze a běhu**.

## 9. Nová verze kódu z Windows
Když ve Windows nahrajete změny na GitHub, na Macu je stáhnete a znovu spustíte:
```bash
cd ~/development/team_run_challenge
git pull
flutter pub get
flutter run --release
```
Xcode si v kroku 6 uložil podepisování do souborů projektu, takže `git pull`
může hlásit konflikt s místními změnami. Pak použijte:
```bash
git stash
git pull
git stash pop
```

## 10. Každých 7 dní
S bezplatným Apple ID podpis vyprší po 7 dnech a aplikace se přestane spouštět.
Stačí iPhone znovu spojit s Macem a zopakovat krok 8. Data ve Zdraví ani v aplikaci
se neztratí.

## 11. Prodlužování platnosti přes Wi-Fi (volitelné)

### Varianta A: Xcode bez kabelu (ruční, ale jednoduché)
1. Jednou připojte iPhone kabelem.
2. V Xcode: Window → Devices and Simulators → vyberte iPhone → zaškrtněte
   **Connect via network**.
3. Příště stačí, aby byl iPhone i Mac na stejné Wi-Fi: přes vzdálenou plochu
   spusťte krok 8. Kabel už není potřeba.

### Varianta B: AltStore (automatická obnova)
AltStore obnovuje podpis sám na pozadí, když je iPhone na stejné Wi-Fi jako Mac
se spuštěným AltServerem. Používá stejné bezplatné Apple ID.

> ⚠️ **Neověřeno:** Není jisté, že HealthKit v aplikaci nainstalované přes AltStore
> bude fungovat. Nejdřív rozjeďte aplikaci přes Xcode (kroky 1–8) a teprve potom
> AltStore vyzkoušejte. Když synchronizace přestane najít běhy, vraťte se k Xcode.

**Instalace AltStore (jednorázově)** podle oficiálního návodu https://faq.altstore.io:
1. Stáhněte **AltServer pro macOS** z https://altstore.io, přesuňte ho do Aplikací
   a spusťte. Objeví se jako ikona v horní liště.
2. Připojte iPhone kabelem, odemkněte ho a potvrďte důvěru počítači.
3. Ve Finderu vyberte iPhone a zapněte **Zobrazovat tento iPhone při připojení k Wi-Fi**.
4. Klikněte na ikonu AltServeru → **Install AltStore** → vyberte iPhone
   a zadejte své Apple ID.
5. Pokud AltServer ohlásí „Install Mail Plug-in…“, nainstalujte ho z menu AltServeru,
   restartujte aplikaci Mail a v Mail → Nastavení → Spravovat moduly zapněte
   `AltPlugin.mailbundle`. Pak instalaci AltStore zopakujte.
6. Na iPhonu: Nastavení → Obecné → VPN a správa zařízení → vaše Apple ID → Důvěřovat.
7. V AltServeru zapněte **Launch at Login**, aby po restartu Macu běžel sám.

**Vytvoření .ipa z projektu** (v Terminálu):
```bash
cd ~/development/team_run_challenge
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
  jako Mac se spuštěným AltServerem. Mac musí být zapnutý a neuspaný (viz krok 1).
- Ručně jde obnovit v AltStore → My Apps → **Refresh All**.
- Firemní, školní nebo veřejné Wi-Fi to může blokovat. Funguje domácí síť.
- S bezplatným Apple ID mohou být aktivní nejvýš **3 aplikace** a AltStore sám
  zabírá jednu.

## Když něco nefunguje
- `command not found: brew` nebo `flutter`: zavřete Terminál, otevřete nový
  a zkuste to znovu. Pokud to nepomůže, zopakujte krok 3.5 (bod 2) nebo 3.7.
- `flutter doctor` hlásí chybu u CocoaPods: spusťte `brew install cocoapods`.
- Xcode iPhone nevidí: iPhone odemkněte, zkontrolujte kabel a potvrzení důvěry
  (krok 7) a Režim vývojáře.

Jinak pošlete celé chybové hlášení z Terminálu nebo Xcode (nejlépe jako text,
zkopírovaný přes sdílenou schránku, ne fotku). Při problému se synchronizací pošlete
i řádky z logu, které obsahují `HealthKitBridge` nebo `Health sync`.
