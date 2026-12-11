# Android-стенд (G1)

Кросс-компиляция форк-компилятором + линк NDK + запуск на устройстве
(adb, три телефона в сети; дефолт — 192.168.0.116:43161).

## Инструмент

    NDK=~/Library/Android/sdk/ndk/25.2.9519653
    CC=$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/clang
    CRYSTAL=~/gogc/crystal/bin/crystal

    # компиляция
    $CRYSTAL build --cross-compile --target aarch64-linux-android \
        -Dgc_none [-Dgcry_block_headers -Dgc_write_barrier] <src>.cr
    # линк (исполняемый файл; -lpcre2-8 нужен спекам)
    $CC --target=aarch64-linux-android33 <src>.o -o <src> -rdynamic -ldl -lm \
        [-L/Users/oleg/egui.cr/etc/arm64-v8a/lib -lpcre2-8]
    # запуск
    adb -s <device> push <src> /data/local/tmp/ && adb -s <device> shell ...

## Статус

- `tls_test.cr` — @[ThreadLocal] на устройстве: настоящий ELF TLS,
  работает per-OS-thread (опровержение #13951 для этого тулчейна) ✅
- gcry hello — компиляция+линк+запуск ✅ (коммит gcry 9f4279a:
  pthread/getdents64-фиксы, снят os.cr-отказ)
- `probe2.cr` — МИНИМАЛЬНЫЙ РЕПРО nursery-краша: первая сборка с
  `nursery_enabled` SIGSEGV на устройстве (главный поток, чанк
  live-объекта выметен; PC в Finalizers::Registry#clear). Без
  барьера и без планировщика — чистый gcry-баг на Android. Хлебные
  крошки для повтора диагноза — в коммит-сообщении gcry 9f4279a.
- `spec_all`-прогон и телефонные цифры pause — ЗАБЛОКИРОВАНЫ этим
  багом (nursery нужна для барьерного стека).

Символизация краша: база из MAP-строк `p2` (печатает их на старте),
офсет → `llvm-nm -n` поиск ближайшего символа; кадры libunwind
мусорные («Unsupported .eh_frame_hdr»).

## Обновление (после фикса mprotect, gcry b8b5f04)

- nursery-краш вылечен: mprotect-VDB выключен по умолчанию на Android
  (r--p чанки + нерезолвящиеся фолты на bionic; подтверждено дампом
  /proc/self/maps из хендлера фолта);
- `barrier_probe` на устройстве: ПОЛНЫЙ цикл барьера ✅ (arm → 184
  записи на 21.7k хитов → minor → old→young выживает → второй цикл);
- `spec_all_android.cr`: 17/20 на устройстве — вся soundness-часть
  зелёная; 3 падения = «мусор реально выметается» (churn/fiber/
  finalizers) — sweep-реклеймация на Android, upstream-нюанс #3;
  at_exit-финальная сборка крашится (нюанс #4, обходится
  `at_exit { LibC._exit(0) }` / `GC.disable` в at_exit);
- `minor_android.cr`: ФАЗЫ минора на устройстве — **mark (drain
  барьера) = 0.00-0.02 мс** ✓✓; sweep ≈ 10 мс; ~85 мс неучтённого
  STW в probe-прогох (суспенд ~9 потоков сигналами);
- `deadline_android.cr`: тёплый минор p50 8-12.5 мс (шум устройства
  до 1.2 с выбросы — SM7475, thermal); авто-full gcry: p50 14-74 мс,
  p99 220 мс. Дедлайн-режим лучше авто, но цена sweep+STW остаётся —
  следующий инкремент (sweepgcry на Android + STW-суспенд).

База для чистых цифр: idle-устройство, экран выкл, airplane mode;
adb-shell — шумная среда.
