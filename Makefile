CRYSTAL ?= crystal

.PHONY: spec bench baseline clean

spec:
	$(CRYSTAL) spec --order random

# Спеки под gcry — форк-компилятором (патч from_kind? обязателен)
FORCRYSTAL ?= ../gogc/crystal/bin/crystal
spec-gcry:
	$(FORCRYSTAL) spec -Dgc_none

bench-gcry:
	$(FORCRYSTAL) build --release -Dgc_none bench/pause_bench.cr -o bench/pause_bench_gcry
	./bench/pause_bench_gcry 40 6 3
	./bench/pause_bench_gcry 5 6 3

bench:
	$(CRYSTAL) run --release bench/pause_bench.cr

# Baseline under Boehm: phone-like live sets (chat100k pre/post NoHeap)
baseline:
	@echo "=== live=40MB (chat100k pre-NoHeap) ==="
	$(CRYSTAL) run --release bench/pause_bench.cr -- 40 6 3
	@echo "=== live=5MB (chat100k post-NoHeap) ==="
	$(CRYSTAL) run --release bench/pause_bench.cr -- 5 6 3

clean:
	rm -rf .crystal

# Флейк-охота: раннер сьюта одной сборкой, бинарь × N без пересборки
spec-once:
	../gogc/crystal/bin/crystal build -Dgc_none -Dgcry_block_headers -Dgc_write_barrier spec_all.cr -o bin/spec_all
	./bin/spec_all
