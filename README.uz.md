<p align="center">
  <img src="Gapir/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Gapir belgisi">
</p>

<h1 align="center">Gapir</h1>

<p align="center">
  macOS uçun ovoz bilan matn teriş. Hammasi kompyuteringizning özida işlaydi.<br>
  Tugmani bosib turing, gapiring, qöyib yuboring: aytganingiz faol oynaga yoziladi.
</p>

<p align="center">
  <a href="README.md">English</a> · <b>Özbekça</b>
</p>

<p align="center">
  <img src="docs/capsule.png" width="720" alt="Gapir kapsulasi: tinglayotganda, tanib olayotganda va matn terilganda">
</p>

Gapir menyu satrida turadigan kiçik ilova. Nutqni
[tinyasr](https://github.com/dkaraush/tinyasr) taniydi va u töliq Mac’ingizning özida
işlaydi: hisob yöq, server yöq, ovozingiz heç qayerga yuborilmaydi.

- **Özbekça birinçi örinda.** Asosiy model özbekçani lotin yoki kirill yozuvida yozadi; rusça
  sözlarni özgarişsiz qoldiradigan rejimi ham bor. Boşqa tinyasr modellarini (inglizça, rusça,
  ukrainça va boşqalar) Sozlamalardan tanlaş mumkin.
- **Har qanday ilovada işlaydi.** Matn klaviaturadan terilgandek kiritiladi, uzun bölsa
  buferdan qöyiladi.
- **Xalaqit bermaydi.** Tugmani bosmaguningizça ekranda heç narsa körinmaydi. Kapsula heç qaçon
  klaviatura fokusini olmaydi va siçqonça bosişlarini tösmaydi.
- **Maxfiy.** Gapir internetdan faqat ikki narsa uçun foydalanadi: siz söraganingizda modelni
  yuklab oliş va özini GitHub’dan yangilab turiş (buni öçirib qöyiş mumkin).
- **Özi yangilanadi.** Yangi versiya orqa fonda yuklab olinadi va tekşiriladi; bitta tugma
  bilan örnatiladi va Gapir qayta oçiladi.
- **Tizimga xos.** Swift 6, SwiftUI va AppKit, uçinçi tomon Swift kutubxonalarisiz. macOS 26 va
  undan yangisida Liquid Glass.

## Örnatiş

1. [Oxirgi relizdan](https://github.com/dilkhushvakhabov/gapir/releases/latest) `Gapir-x.y.z.dmg` faylini
   yuklab oling.
2. Uni oçib, **Gapir**ni **Applications** papkasiga sudrab taşlang.
3. Gapir’ni işga tuşiring. Birinçi oçilganda u kerakli ruxsatlarni söraydi va özbekça modelni
   (34 MB) yuklab oladi.

Apple Silicon protsessorli Mac va macOS 14 yoki undan yangisi kerak. Relizlar Developer ID
bilan imzolangan va Apple notarizatsiyasidan ötgan.

## Işlatiş

1. **Öng Option** tugmasini bosib turing. 150 ms dan keyin ekran pastida kapsula paydo böladi.
   Mikrofon faqat tugma bosib turilgandagina oçiq.
2. Gapiring. Tanilgan matn kapsulada körinib boradi.
3. Tugmani qöyib yuboring. Butun yozuv töliq kontekst bilan yana bir marta taniladi va şu matn
   faol ilovaga yoziladi.

Bosib turganda Esc yozuvni bekor qiladi. Boşqa tugma bosilsa (yoki heç narsa tanilmasidan oldin
siçqonça bosilsa) yozuv jimgina bekor böladi, şuning uçun Option+harf va Option bilan bosiş
odatdagidek işlayveradi. 0,3 soniyadan qisqa bosişlar hisobga olinmaydi; yozuv 120 soniyadan
keyin özi töxtaydi.

Menyu satridagi belgi holatni körsatadi; menyusida oxirgi matn (bosilsa nusxalanadi),
Sozlamalar, Gapir haqida va Çiqiş bor.

<p align="center">
  <img src="docs/onboarding.png" width="330" alt="Birinçi işga tuşiriş oynasi">
  &nbsp;
  <img src="docs/settings.png" width="330" alt="Sozlamalar: Umumiy">
</p>

### Sozlamalar

| | |
| --- | --- |
| Tezkor tugma | Öng Option, çap Option, öng Command yoki Fn |
| Matn kiritiş | Klaviatura orqali yoki buferdan qöyiş (buferdagi avvalgi narsa qaytariladi). 300 belgidan uzun matn doim buferdan qöyiladi |
| Matn | Matndan keyin böş joy; apostrof turi; oxiridagi `...` ni olib taşlaş |
| Model | Boşqa modelni yuklab oliş yoki öz faylingizni tanlaş; qaysi yozuvlarni taniş; beam search |
| Kapsula | Pastda, Dock ustida yoki tepada |
| Interfeys | Özbekça yoki inglizça; tizimga kirganda işga tuşiriş |
| Yangilaniş | Kuniga bir marta yangi versiya tekşiriladi (öçirib qöyiş mumkin). Yangi versiya yuklab olinadi va tekşiriladi, keyin Gapir söraydi: “Örnatiş va qayta oçiş” yoki “Keyinroq” |

### Özbekça imlo

Özbekça model yangi lotin alifbosida yozadi: `ö ğ ş ç` (tutuq belgisi uçun `ʼ`). Gapir matnni
aynan şu holiça teradi. Sozlamalar › Matn bölimida faqat apostrofni özgartiriş (özgarişsiz,
`ʻ` U+02BB yoki oddiy `'`) va uzilib qolgan gap oxiridagi `...` ni olib taşlaş mumkin.

## Ruxsatlar va maxfiylik

| Ruxsat | Nima uçun | Berilmasa |
| --- | --- | --- |
| Mikrofon | Tugma bosib turilganda ovozni yoziş | Kapsula buni aytadi; heç narsa yozilmaydi |
| Accessibility | Matnni teriş va tezkor tugmani eşitiş | Tezkor tugma sezilmaydi. Faqat teriş işlamasa, matn buferda qoladi |
| Input Monitoring | Faqat Accessibility berilgan bölsa ham tugma sezilmasa | - |

Birinçi işga tuşirişda ilova bu ruxsatlarni birma-bir söraydi; holati Sozlamalar › Ruxsatlar
bölimida körinib turadi. Gapir işlab turganda berilgan ruxsat darhol kuçga kiradi, ilovani
qayta işga tuşiriş şart emas.

Gapir nimani saqlaydi: sozlamalaringizni va yuklab olingan modellarni
(`~/Library/Application Support/Gapir/models/`). Yozuvlar faqat xotirada turadi, oxirgi matn
ham ilova yopilgunça xotirada saqlanadi. Analitika yöq.

Gapir kuniga bir marta GitHub’dan oxirgi reliz raqamini söraydi va u yangiroq bölsa, uni
yuklab oladi. Bu sörovlarda siz yoki Mac’ingiz haqida heç narsa yuborilmaydi. Sizdan
söramasdan heç narsa örnatilmaydi; hammasini Sozlamalar › Umumiy bölimida öçirib qöyiş mumkin.

Yuklab olingan versiya faqat macOS uni tasdiqlasa örnatiladi: bu Gapir ekani, özgartirilmagani
va işlab turgan nusxa bilan bir xil Developer ID bilan imzolangani. Agar örnatilgan nusxa özini
almaştira olmasa (manba koddan yiğilgan yoki yoziş mumkin bölmagan papkada tursa), u faqat yangi
versiya haqida xabar beradi va uning sahifasini oçadi.

## Manba koddan yiğiş

Xcode 26 yoki undan yangisi, [XcodeGen](https://github.com/yonaskolb/XcodeGen) va Rust
(`aarch64-apple-darwin` targeti bilan) kerak.

```sh
brew install xcodegen
rustup target add aarch64-apple-darwin

git clone --recurse-submodules https://github.com/dilkhushvakhabov/gapir.git
cd gapir
xcodegen generate
open Gapir.xcodeproj            # keyin Run
```

Batafsil (imzolaş, testlar, reliz, loyiha tuzilişi):
[README.md](README.md#building-from-source), inglizça.

## Hissa qöşiş

Xatolar haqidagi xabarlar va pull request’lar xuş kelibsiz: [CONTRIBUTING.md](CONTRIBUTING.md)
(inglizça). Versiyalar orasidagi özgarişlar [CHANGELOG.md](CHANGELOG.md) faylida.

## Litsenziya

Copyright © 2026 dilkhushvakhabov.

Gapir erkin dastur: **GNU General Public License 3-versiyasi yoki undan keyingisi**
(GPL-3.0-or-later) asosida tarqatiladi; [LICENSE](LICENSE) fayliga qarang.

U dkaraush yaratgan [tinyasr](https://github.com/dkaraush/tinyasr) va uning modellari asosida
qurilgan (ular ham GPL-3.0-or-later). Özbekça model [kotib.ai](https://kotib.ai/) bilan
hamkorlikda öqitilgan. Ovoz faolligini aniqlaş uçun
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT) işlatiladi. Modellar asosan
[YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (CC BY 3.0) maʼlumotlarida öqitilgan.
