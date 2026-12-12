# >G0< Полигон: спеки, метр пауз, базлайн

Контракт корректности + измеритель пауз, зелёные/оцифрованные под Boehm
— это точка отсчёта для каждого следующего шага (A/B).

# {done|feature} >G0-T01< Спека-контракт сборщика

spec/: soundness (графы/списки/крупные объекты/hash), fiber roots
(паркованные файберы, мёртвый файбер), стек/union (decoy-Int64,
StaticArray), C interop (non-moving идентичность, GC_add_roots),
финалайзеры, churn. Зелёная под Boehm: 18 examples, 0 failures.
Дальше та же спека гоняется под gogc — без изменений.

# {done|feature} >G0-T02< Метр пауз + базлайн Boehm

bench/pause_bench.cr: честные STW-окна (PRE_STOP_WORLD→POST_START_WORLD)
через GC_set_on_collection_event, отдельно mark-фаза; режимы forced
collect и авто-сборки при churn. Базлайн (M-серия, release): live 40 МБ
→ авто 4.58 мс (mark 4.55 мс = 99% паузы); live 5 МБ → p50 0.60 мс.
make baseline воспроизводит.

# {done|feature} >G0-T03< Клоны: форк компилятора и gcry

Сделано: crystal/ — клон ~/crystal (1.22.0), собирается make'ом
(LLVM 23.1); gcry/ — клон sdogruyol/gcry v0.40.0+. gogc-спеки зелёные
ОБА режима: Boehm 18/18, gcry 17/17 (-Dgc_none, GC_add_roots-тест
boehm-only). pause_bench работает под обоими (A/B-цифры в README).

# {done|feature} >G0-T04< Первый патч форка: LLVM::Attribute.from_kind?

gcry master ICE'ился на LLVM 23 («Missing hash key for value: 104» —
nofpclass, LLVM 15+): attributes() итерирует все kind'ы и from_kind
крешится на незнакомых. Патч в crystal/src/llvm/{enums.cr,function.cr}:
член NoFPClass + fail-soft from_kind? (unknown kind пропускается).
После патча gcry собирается форком, спеки зелёные. Кандидат в
upstream crystal-lang.

# >G1< Фаза A: рантайм-база из gcry

Портируем gcry на мобилу (это условие всего плана) и включаем
дедлайн-политику на полном mark-sweep: сборки только в idle.

# {done|feature} >G1-T01< Android: порт

СДЕЛАНО (коммиты gcry 9f4279a, b8b5f04; gogc 9626d14, 0d9a2ee):
- TLS-блокер ЛОЖНЫЙ: @[ThreadLocal] на устройстве — настоящий ELF TLS
  (tls_test.cr; #13951 устарел на этом тулчейне);
- os.cr-отказ снят; pthread → стдлибные биндинги bionic; getdents64 →
  syscall(217);
- **nursery-краш ПОЧИНЕН**: корень — mprotect-VDB по умолчанию
  (allow=true для process GC) при недоступном soft-dirty → PROT_READ
  чанки + нерезолвящиеся фолты на bionic. Диагноз: дамп
  /proc/self/maps из хендлера фолта (адрес в r--p heap-регионе) +
  GCRY_DISABLE_MPROTECT=1 (exit 0). Фикс: allow_mprotect_barrier =
  false на Android (gcry b8b5f04);
- БАРЬЕР НА УСТРОЙСТВЕ: полный цикл ✅ (arm → 184 записи на 21.7k
  хитов → minor → old→young жив);
- spec 17/20 на устройстве (soundness вся зелёная);
- ФАЗЫ минора на устройстве: **mark (drain) = 0.00-0.02 мс** ✓;
  sweep ≈ 10 мс; STW-суспенд шумит (до ~85 мс неучтённого в probe);
- тёплый минор p50 8-12.5 мс (SM7475, шум до 1.2 с) против
  авто-full 14-74 мс (p99 220).

ОСТАЮТСЯ (Android-нюансы, задокументированы):
- «Sweep не реклеймит» + «at_exit-краш» ОКАЗАЛИСЬ артефактом харнеса:
  at_exit { GC.disable } был зарегистрирован ПОСЛЕ require "spec" —
  LIFO выполнял его ДО примеров (GC выключен на время тестов!).
  Правильный порядок (регистрация ДО require) → 17/17 × 3 + exit=0
  на устройстве (spec_all_android.cr, минус gogc_barrier_spec);
- gogc_barrier_spec на устройстве: ПОЧИНЕНО (gcry, gogc-write-barrier).
  Диагноз (SEGV-хендлер с дампом карт/регистров + DWARF-символизация
  кросс-объектника): фолт = `@results[status] << result` в спек-
  машинерии, адрес в РАЗМАПЛЕННОМ регионе — live young Array-буфер
  выметен минором и чанк ушёл в release. Корень: ДЫРА SOUNDNESS
  remembered set — спек-машинерия мутировала old→young МЕЖДУ
  ensure(disarm) барьерного теста и setup(arm) следующего; мутации
  вне окна не записаны, а minor при gogc_compiler_barrier=true
  пропускает old-walk и доверяет кольцу → буфер не помечен → выметен.
  Фикс (3 части):
  1. `gogc_wb_gapped` (collect.cr): сеттер барьера (в обе стороны) и
     abort_incremental ставят gap → следующий minor делает полный
     old-walk (кольцу не доверяем). Сбрасывается ТОЛЬКО завершённым
     old-walk'ом — major НЕ сбрасывает (транзитивный mark не создаёт
     записей remembered set);
  2. major СОХРАНЯЕТ кольцо: `WriteBarrier.arm(..., keep_ring)` +
     `arm_page_barrier_after_major → preserve_wb_ring: true` — major
     не дренирует кольцо (scan_old — только миноры), записи (мутации
     с прошлого минора) обязаны пережить его, иначе следующий минор
     потеряет рёбра;
  3. trust-dirty тоже гейтится gap'ом.
  Цена: одноразовый full old-walk в первом minor после включения
  барьера (замер deadline_bench 5MB: p50 не изменился, единственный
  выброс ~7.7 мс = тот walk). Верификация: macOS 20/20 × 4, устройство
  20/20 × 3 + exit=0 (ВКЛЮЧАЯ gogc_barrier_spec — впервые);
- STW-суспенд на bionic — потенциально дорогой (сигналы ~9 потокам).
Следующий шаг: STW-суспенд (оставшиеся ~10 мс минора — sweep; см.
minor_android.cr фазы).

ЧИСТЫЕ ЦИФРЫ (2026-12, marble/SM7475, экран ВЫКЛ, wifi-adb, барьер,
фикс soundness): minor-фазы (LIVE_MB=5, GARBAGE_MB=1.5):
minor#0 (gap-walk после включения) pause=5.2, затем тёплые
pause=0.2-0.6 мс, mark=0.00, sweep=0.77-0.88, clear=0.12-0.15;
deadline_bench 300 кадров 60 fps churn 6 МБ/с: step p50=0.94,
p95=4.66, p99=5.13, max=5.13 мс, spikes 0/300 (37 миноров, 2 idle-
major ~4.5 мс). Прежние «тёплый минор p50 8-12.5 мс» были без
барьера (old-walk): на устройстве барьер ускоряет минор ~10×.
Хвост p95/p99 = sweep (~0.8 мс) + idle-major'ы — территория
lazy-sweep (G4-T02). Экран гасится `input keyevent 26`; MIUI
блокирует инъекцию power/wakeup из shell — будит только кнопкой.

# {todo|feature} >G1-T02< iOS: включить darwin-путь

aarch64-apple-ios — это darwin; STW через Mach, как bdwgc в egui.cr
iOS-билдах. Проверить кодоген-флаги (flag?(:darwin) на ios-таргете),
подключить. Критерий: cross-compile в etc/aarch64-apple-ios-стек
egui.cr, живое приложение запускается.

# {todo|feature} >G1-T03< Windows smoke

Собрать gogc-рантайм на x86_64-windows-msvc, gcry-механика там уже
есть. Критерий: pause_bench запускается.

# {todo|feature} >G1-T04< Дедлайн-планировщик: сборки в idle

Политика в рантайме: auto-GC отключён; цикл кадра (или idle-детектор)
дергает GC.step(deadline). Бюджет задаётся (env/API), воркеры
останавливаются по истечении. Критерий: pause_bench auto-режим —
паузы только в step-вызовах, кадр без вызова step — без сборок.

# >G2< Фаза A+: включить готовые поколения/инкрементальность gcry

ОБНАРУЖЕНО (gogc/gcry, v0.40.0+): у gcry УЖЕ есть весь механизм —
barrier.cr (soft-dirty pagemap на Linux как remembered set БЕЗ
mprotect-фолтов, mprotect — фолбэк), GCRY_NURSERY (young-регионы +
old→young скан по dirty-страницам), GCRY_INCREMENTAL /
collect_a_little(work_units) (нарезаемый mark с dirty-ресканом),
паузы в HDR-гистограмме. Фаза A — не «написать», а «включить,
настроить под дедлайн и замерить».

# {done|feature} >G2-T01< Собрать gcry нашим форком (1.22)

Сделано вместе с G0-T04: ICE на brew-Crystal 1.21.1 лечится патчем
from_kind?, форк собирает gcry, gogc-спеки зелёные под -Dgc_none.
Десктопный A/B пауз (pause_bench, M-серия): live 40 МБ — gcry auto
p50 1.56 мс (11 сборок) против boehm 4.58 мс (1 сборка); live 5 МБ —
gcry 1.23 мс против boehm 0.60 мс. gcry пока НЕ быстрее на малом live —
ожидаемо, там его толстые корни/скан; выигрыш появится с nursery
(G2-T03) и инкрементальностью (G2-T02).

# {done|feature} >G2-T02< Дедлайн-политика поверх collect_a_little

Сделано: `src/gogc.cr` (Gogc::Scheduler: GC.disable → авто-сборки
выключены; step(deadline) — докраска инкрементального цикла слайсами /
minor по young-долгу (дельта total_bytes; bytes_since_gc НЕ подходит —
его сбрасывает только major); idle_major только по вызову приложения;
кольцо пауз без аллокаций) + `bench/deadline_bench.cr` (симуляция
кадров 60/120 Гц, churn 6 МБ/с, A/B deadline|auto).

Замер (macOS, барьера нет): см. вывод G2-T03 — механика планировщика
работает (мажоры только в idle, миноры по долгу), но СТОИМОСТЬ minor
на macOS без dirty-барьера делает режим хуже авто (см. ниже).

# {todo|feature} >G2-T03< Nursery + soft-dirty: включить и настроить

НАЙДЕНО (замеры, bench/minor_probe.cr, фазовые таймеры gcry):
- gcry-minor ВСЕГДА делает полный old-walk (scan_old_for_nursery
  _pointers с одноуровневым chase) — dirty-страницы только ДОПОЛНЯЮТ
  обход (soundness-first после WSL soft-dirty false-negative бага,
  автор не доверяет барьеру);
- стоимость minor НЕ зависит от nursery (old-walk!): 6.6 мс на 5 МБ
  live (разложение: old-walk ~6.5, roots 0.03, static 0.24, sweep 0.9);
  в 5-секундном прогоне с накоплением мусора в old (мажоров мало) —
  p50 11.3 мс; live 40 МБ — p50 30.6 мс, 32/300 кадров пробиты;
- контроль: авто-режим gcry (nursery off, полные сборки) — p50 1.4 мс
  на том же workload. ВЫВОД: поколенческая фаза A ВНЕ Linux проигрывает
  полным сборкам; цель ≤0.5 мс недостижима без remembered set.

Сделан патч нашего клона gcry: `nursery_trust_dirty` (по умолчанию
off = апстрим; при включении minor пропускает old-walk, если
soft-dirty зонд прошёл, бэкенд вооружён и dirty-скан дошёл чисто).
Спеки на macOS зелёные (патч там no-op — Darwin-барьера нет).
ОСТАЁТСЯ: замер на Linux (нет локального Linux/Docker): собрать
`bench/deadline_bench.cr` с -Dgc_none -Dgcry_block_headers,
`heap.nursery_trust_dirty = true`, сравнить minor p50 с/без патча +
long-run на ядрах-зондерах (WSL под запретом). Если dirty-only minor
даёт <0.5 мс на 5 МБ — Phase A на Android с рабочим pagemap жива;
если pagemap закрыт — критический путь окончательно G3 (барьер
компилятора). КРИТЕРИЙ: числа в этом файле.

# >G3< Фаза B: форк компилятора — write barrier

См. docs/BARRIER_DESIGN.md: IR-пасс на store'ы указательных типов,
барьер по адресу слота, alloca-фильтр, -Dgc_write_barrier (default off).

# {done|feature} >G3-T01< LibLLVM-добавки + диагностический пасс

Сделано: биндинги (position_before, is_a_store/alloca/gep/global/
call/function, get_called_value) + `Crystal::WriteBarrierPass`
(codegen/write_barrier.cr): обход IR после кодогена, классификация
store'ов. Включение `--define gc_write_barrier`, статистика
`--define gc_write_barrier_stats` (hello-сэмпл: 25830 stores,
barriered 1049, stack/global 8882, scalar 15915, aggregate 378,
memcpy 16). По пути чинен upstream-баг форка: LLVM opaque pointers —
Function#function_type возвращает NULL → CreateCall SEGV (fix: тип
строится пассом явно).

# {done|feature} >G3-T02< Налог барьера: замер

Финальный (реальный fast path, extern-глобалы): array-store
0.7→1.0 нс/op, hash 3.9→5.4, ivar-список 7.2→10.1 (+0.3…+3 нс).
No-op v1 с atomic-счётчиком был 3.7-19.5 нс — урок: hot path барьера
должен жить в data-сегменте, не в Crystal-объектах.

# {done|feature} >G3-T03< Настоящий барьер: remembered set + drain

СДЕЛАНО ЦЕЛИКОМ, звук проверен:
- пасс v2: барьер по БАЗЕ объекта (GEP-цепочка снята) + aggregate-
  store + llvm.memcpy — покрывает union/структуры-по-значению;
- хранилище — extern-глобалы в data-сегменте (`lib LibGogcWB`,
  определения ставит пасс, нулём; мульти-модульно — только в юните
  с телом fun, иначе duplicate symbols). КРИТИЧНО: класс-переменные
  на пути барьера = boot-deadlock через __crystal_once → Thread.current
  → барьерный store → рекурсия (поймано и зафиксировано sample-стеком);
- окно записи arm/disarm: сеттер heap.gogc_compiler_barrier= ОТКРЫВАЕТ
  окно сразу (иначе мутации до первой сборки теряются → UAF, пойман
  realloc-гардом gcry); disarm на входе run_collection (сборщик сам
  мутирует кучу), arm на arm_page_barrier_after_collect;
- drain в scan_old_for_nursery_pointers: find_object → скан объекта
  ЦЕЛИКОМ; переполнение ринга (256k) → полный old-walk;
- soundness: spec/gogc_barrier_spec.cr 3/3 (old→young мутации,
  Hash-буфер, churn+live) + полный сьют 20/20 под
  -Dgc_none -Dgcry_block_headers -Dgc_write_barrier.

ЗАМЕР (macOS, deadline_bench, 60 fps, churn 6 МБ/с, миноры
scheduler'ом):
| live        | minor до (old-walk) | minor с барьером |
|-------------|---------------------|------------------|
| 5 МБ        | p50 11.3 мс         | p50 2.05, p99 3.80 |
| 40 МБ       | p50 30.6, 32/300 кадров пробито | p50 1.84, p99 3.20, 0/300 |
Old-walk устранён (пауза перестала зависеть от live). Остаток ~2 мс:
drain ринга БЕЗ дедупа (27k записей/window: аллокации пишут ivar'ы),
sweep nursery (~0.9 мс), static roots (~0.24), STW-механика.

# {done|feature} >G3-T04< Drain: дедуп + фильтр young-записей

СДЕЛАНО (частично): tag-дедуп (sound, direct-map 64k×UInt64, эвикция
теряет подсказку, не запись) — minor p50 2.05 → **0.64-0.70 мс**,
p99 0.73-1.64. По пути пойман и починен флейк-краш SIGBUS: zero_tags
получал БАЙТЫ вместо СЛОВ → запись 4 МБ за границу 512КБ-буфера
(проявление зависело от ASLR — выглядело как «нестабильный кэш»).
NURSERY-фильтр по заголовку блока РЕАЛИЗОВАН И ОТБРОШЕН: unsound
(GEP-база — часто интерьерный указатель/C-память, «флаги» = данные →
случайный пропуск записи → выметание live young, SIGBUS в minor;
пойман бисектом, см. gogc_barrier.cr). Верификация: spec_all.cr —
одна сборка, бинарь 10× подряд зелёный (20/20).

СДЕЛАНО ЦЕЛИКОМ:
- (а) young-фильтр: реестр диапазонов nursery-чанков в extern'ах
  (rebuild на arm — each_chunk, авторитетно в collect-контексте; add
  при map_chunk с NURSERY-флагом; гонка add/читатель теряет только
  фильтрацию, не запись — sound; реестр полон (64) → фильтр off).
  Dormant nursery-чанки в реестре: ожить могут только как nursery;
- (б) MT-харднинг: слот кольца — atomicrmw(:add) (read+write терял
  записи при гонке), hits — атомарно; теги — hint, гонки безопасны;
- (в) abort_incremental re-arm'ит окно.

ЗАМЕР (macOS, deadline_bench, churn 6 МБ/с): minor live 5 МБ —
**p50 0.33-0.35, p95 0.39-0.44, p99 0.56-0.58 мс**; live 40 МБ —
p50 0.36-0.39, p95 0.41-0.54, p99 1.6-2.3. Кольцо: 352 записи на
6.05 млн хитов (фильтр+дедуп), overflow нет. p99-хвост НЕ drain
(352 ≈ 0): фазы минора после major / разогрев — территория G4
(lazy sweep, конкурентный mark). Налог барьера в покое:
+0.3…+3 нс/store (tax-бенч стабилен).

Верификация: spec_all.cr × 5 (20/20), бенч × 3 стабилен,
3 режима спек зелёные.

# >G4< Фаза B: конкурентный mark (полная Go-модель)

# {done|feature} >G4-T01< STW-снапшот корней + конкурентные воркеры

СДЕЛАНО (2026-12): инкрементальный (нарезанный) mark стал SOUND на
Darwin/bionic — remembered set компиляторного барьера ЗАМЕНЯЕТ
page-dirty (которых там нет):
- `incremental_barrier_possible?` → true при gogc_compiler_barrier;
  begin_incremental не роняет цикл при backend none;
- финишный слайс дренирует кольцо (`drain_wb_ring_for_incremental`):
  word-scan ТЕЛ мутированных между слайсами объектов → каждое поле в
  mark stack (пере-материализация рёбер, семантика dirty-страниц);
  переполнение ринга = потеря → честный abort в полный collect;
- begin/слайсы DISARM'ят окно на время STW (MarkStack — raw mmap ВНЕ
  кучи: барьерные push'ы заливали кольцо 262k no-block записей →
  overflow → циклы вечно абортились, heap рос); re-arm на выходе
  СОХРАНЯЕТ кольцо (записи нужны финишу и следующим минорам);
- реестр nursery-чанков NUR_MAX 64 → 1024 (открытый цикл держит
  миноры → nursery копит десятки МБ → реестр полон → young-фильтр
  off → flood);
- Scheduler: idle_major НАРЕЗАЕТ major (collect_a_little) при
  включённом барьере, последующие step() докрашивают слайсами под
  дедлайн; ПОЙМАН давний баг: `timed {}` глотал результат блока —
  `done` получал длительность (всегда truthy) → цикл докраски рвался
  после ОДНОГО слайса, major не сходился.

ЗАМЕР (deadline_bench, 60 fps, churn 6 МБ/с): macOS live 40 МБ —
900 кадров, 20.5k слайсов, p50 0.009, p95 0.011, p99 0.02-0.05 мс,
0/900 спайков, heap стационарен (78 МБ), два прогона идентичны.
Устройство (marble, экран выкл): live 40 МБ — слайсы p50 0.012,
p95 0.022, p99 0.076 мс; live 5 МБ — p50 0.012, p95 0.071,
p99 4.1. КРИТЕРИЙ STW p99 ≤ 0.3 мс — достигнут для mark-слайсов.
ОСТАТОК: финишный слайс делает sweep В СТОПЕ (max 11 мс macOS /
28 мс устройство при 40 МБ) — это G4-T02. Спеки: macOS 23/23 ×3
(+3 новых в spec/gogc_incremental_spec.cr), устройство 23/23 + exit=0.

# {todo|feature} >G4-T02< Чёрная аллокация + lazy sweep

Критерий: soundness-спека под конкурентным mark зелёная (стресс:
мутировать во время сборки).

ИССЛЕДОВАНО (2026-12, gcry aaf137e), ДЕФОЛТ ОСТАВЛЕН in-stop:
- вынос sweep финишного слайса в idle-слот (run_pending_lazy_sweep +
  drain перед begin/run_collection + чёрная аллокация на pending-окно
  + gapped): звук ОТКРЫТ — пост-STW sweep вне коллекторской секции
  SEGV'ит спеки (изоляция GCRY_DISABLE_LAZY_SWEEP=1 зелёная). Нужно:
  EC1-подобная секция для внешнего sweep'а (stw_owner/
  block_other_heap/блокировки классов) — отдельная задача;
- пост-STW sweep В ВЫЗОВЕ финиша: 23/23 зелёные, НО регресс кадра:
  89 мс шагу на хипе 152 МБ (after_world sweep реклеймит меньше,
  хип ×2) против 11 мс in-stop на 78 МБ. Не дефолт.
- Чёрная аллокация (gate @lazy_sweep_pending у
  heap_set_mark_allocating) и drain-хуки ЗАЛЕЖАЛИСЬ ГОТОВЫМИ для
  следующего захода.
- Замечание к цифрам G4-T01: контрольный перзамер этой же конфигурации
  ПОСЛЕ остывания дал те же цифры (p50 слайса 36 мкс против 10 мкс,
  хип 160 МБ против 78 МБ, p99 0.28 против 0.02-0.05) — расхождение
  СТРУКТУРНОЕ, не тепловое. Дефолт-путь кода формально идентичен
  G4-T01 (проверены: чёрная аллокация no-op, drains no-op, флаг off);
  подозреваемое — latch_sweep_mutator_count в финишe (оставляет
  @sweep_multi_latch) или меж-замерная деградация другого рода.
  НУЖЕН БИСЕКТ: git stash T02-изменений gcry → пересборка бенча →
  сравнение (первое, что делать в следующем заходе; G4-T01-цифры
  верить до подтверждения).

# {todo|feature} >G4-T03< Финальный приёмочный замер

pause_bench: live 40 МБ + churn 6 МБ/с → авто-пауза p99 ≤ 0.5 мс,
STW-часть p99 ≤ 0.3 мс. Телефон: egui.cr chat-fling, HUD-строка.

# >G5< Точность: heap maps по type_id

type_id уже в заголовке каждого объекта; компилятор знает layout
ivar'ов → карта указательных полей → точный mark кучи (меньше
false retention и работы). Критерий: замер live-overhead ↓, спеки
зелёные.

# >G6< A/B-отчёт и апстрим

Сводная таблица vs Boehm (паузы/throughput/RSS), PR в gcry
(nursery/concurrent mark), RFC -Dgc_gcry в crystal. Отчёт в
egui.cr/plans/ — что берём в прод.
