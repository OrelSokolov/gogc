# gogc — тренировочный полигон Go-модели GC для Crystal

Цель: сборщик мусора для egui.cr-класса приложений с **паузой ≤ 0.5 мс**
и **дедлайн-семантикой** (бюджет времени на шаг), non-moving,
кроссплатформенный (macOS / Linux / Windows / Android / iOS),
совместимый с C-расширениями (сырые указатели в C остаются валидными).

## Структура

- `spec/` — GC-агностичный контракт корректности (зелёный под Boehm
  сегодня, под gogc — завтра): soundness, fiber roots, стек/union,
  C interop, финалайзеры, churn.
- `bench/pause_bench.cr` — измеритель честных STW-пауз
  (`PRE_STOP_WORLD → POST_START_WORLD`) + отдельно mark-фаза.
  Параметры: live МБ / churn МБ/с / длительность.
- `docs/ARCHITECTURE.md` — целевая архитектура (Go-модель).
- `docs/BARRIER_DESIGN.md` — дизайн write-barrier пасса для форка компилятора.
- `plans/gogc.tasks.md` — план работ (taskdown-грамматика).
- `crystal/` — форк компилятора (клон ~/crystal, барьер в codegen).
- `gcry/` — клон gcry: база рантайма (STW-суспенд, fiber roots, bitmap
  allocator уже написаны на Linux/macOS/Windows).

## Быстрый старт

    make spec          # контракт корректности (сейчас: Boehm)
    make baseline      # паузы Boehm: live 40/5 МБ, churn 6 МБ/с

## Базлайн (эта машина, M-серия, release, churn 6 МБ/с)

| live | Boehm (auto) | gcry 0.40 (auto) | gcry forced |
|------|--------------|------------------|-------------|
| 40 МБ | **4.58 мс** (n=1; mark = 99% паузы) | p50 1.56, p99 4.26 мс (n=11) | 1.58 мс |
| 5 МБ  | p50 0.60, p99 0.82 мс | p50 1.23 мс (n=10) | 1.30 мс |

Телефонные ядра ~3-4× медленнее: 40 МБ live → ~14-18 мс (наблюдаемые
пользователем 3-8 мс на меньшем live). Вывод тот же, что в
egui.cr/plans/m2-gc.tasks.md: пауза = mark ∝ live-набору указателей.

A/B-инструментарий: `make spec` (Boehm) / `crystal spec -Dgc_none`
(форк-компилятором из crystal/ — gcry); `make baseline` /
`crystal build --release -Dgc_none bench/pause_bench.cr` (gcry-режим).

## Дедлайн-режим (Gogc::Scheduler) и write-barrier (G3) — macOS

`crystal build --release -Dgc_none -Dgcry_block_headers
[-Dgc_write_barrier] bench/deadline_bench.cr` — симуляция кадров
(60/120 Гц, churn 6 МБ/с), A/B `MODE=deadline|auto`;
`bench/minor_probe.cr` — разложение minor по фазам gcry;
`bench/barrier_tax.cr` — налог барьера на мутации;
`bench/barrier_probe.cr` — smoke барьера end-to-end.

| live | авто-full gcry | minor (old-walk) | барьер v1 | + tag-дедуп | + young-реестр (G3-T04) |
|---|---|---|---|---|---|
| 5 МБ | p50 1.4 мс | p50 11.3 мс | p50 2.05 | p50 0.64 | **p50 0.33, p95 0.40, p99 0.57** |
| 40 МБ | — | p50 30.6, 32/300 кадров | p50 1.84 | p50 0.70 | **p50 0.38, p95 0.48, p99 1.7, 0/300** |

Барьер устранил old-walk: пауза перестала зависеть от live-набора
(12-32× против old-walk). Tag-дедуп — sound (эвикция теряет подсказку,
не запись). NURSERY-фильтр по заголовку — отброшен как unsound
(интерьерные базы; задокументировано в gogc_barrier.cr).
Спеки: 20/20 × 3 прогона под `-Dgc_none -Dgcry_block_headers
-Dgc_write_barrier`. Остаток: p99-хвост от ~27k young-записей в drain
(sound-фильтр реестром nursery-чанков — G3-T04), затем G4
(конкурентный mark, чёрная аллокация, lazy sweep).

Soundness-фикс окна записи (2026-12, пойман на Android): мутации
old→young ВНЕ окна (между сеттером-выключением и следующим arm;
сеттер-включение; abort_incremental, сбрасывающий ring) не записаны
remembered set'ом, а minor пропускал old-walk при включённом
gogc_compiler_barrier → live young выметался → munmap → SEGV.
Фикс: `gogc_wb_gapped` (сеттер/abort → следующий minor делает полный
old-walk; сбрасывает ТОЛЬКО сам old-walk — major не восстанавливает
инвариант) + major сохраняет кольцо (`WriteBarrier.arm(keep_ring)`,
`arm_page_barrier_after_major → preserve_wb_ring: true`). Устройство:
полный сьют 20/20 × 3 + exit=0 (включая gogc_barrier_spec — впервые).

## G4-T01: нарезанный инкрементальный mark (2026-12)

Компиляторный барьер заменяет page-dirty на Darwin/bionic:
инкрементальный цикл gcry (collect_a_little) теперь sound без
soft-dirty/mprotect — финишный слайс дренирует remembered set
(word-scan тел мутированных объектов → mark stack), окно записи
disarm'ится на время STW-слайсов (MarkStack в raw mmap заливал кольцо
no-block'ами), кольцо переживает слайсы и major'ы. Scheduler#idle_major
нарезает major, step() докрашивает слайсами под дедлайн (по пути
пойман баг: `timed {}` глотал результат блока → докраска рвалась
после одного слайса). Замер (deadline_bench, 60 fps, churn 6 МБ/с):
macOS live 40 МБ — p50 0.009 / p95 0.011 / p99 0.02-0.05 мс, 0/900
спайков, heap стационарен; устройство (SM7475, экран выкл) —
p50 0.012 / p95 0.022 / p99 0.076 мс. Остаток паузы: финишный sweep
в стопе (max 11/28 мс) — G4-T02 (lazy sweep гейтится TLAB).

Верификация флейков: `spec_all.cr` — раннер сьюта одной сборкой
(`crystal build -Dgc_none -Dgcry_block_headers -Dgc_write_barrier
spec_all.cr`), бинарь гоняется × N без пересборки (флейк-охота на
ASLR-зависимых багах: так пойман bytes/words- overrun в zero_tags).

Целевые цифры gogc (Go-модель): авто-пауза p99 ≤ 0.5 мс при live 40 МБ
и churn 6 МБ/с, mark конкурентный, STW только снапшот корней.

Целевые цифры gogc (Go-модель): авто-пауза p99 ≤ 0.5 мс при live 40 МБ
и churn 6 МБ/с, mark конкурентный, STW только снапшот корней.

Целевые цифры gogc (Go-модель): авто-пауза p99 ≤ 0.5 мс при live 40 МБ
и churn 6 МБ/с, mark конкурентный, STW только снапшот корней.
