.PHONY: test synth check lint clean
RTL := rtl/sram_bisr.sv

test:
	mkdir -p build
	iverilog -g2012 -s test -o build/test $(RTL) tb/test.sv
	vvp build/test +trace > build/run.log
	set -e; for cfg in "3 8 1" "5 16 4" "8 32 2"; do \
	  set -- $$cfg; \
	  iverilog -g2012 -s test -Ptest.AW=$$1 -Ptest.DW=$$2 -Ptest.SPARES=$$3 -o build/smoke $(RTL) tb/test.sv; \
	  vvp build/smoke +smoke >> build/run.log; \
	done
	grep '^PASS' build/run.log > build/verification.txt
	cat build/verification.txt
	python3 tb/wave.py

lint:
	verilator-cli --lint-only -Wall $(RTL)

synth:
	python3 tb/synth.py

check: test synth
	diff -u reports/verification.txt build/verification.txt
	diff -u reports/synthesis.csv build/synthesis.csv
	diff -u reports/repair.svg build/repair.svg
	diff -u reports/trace.csv build/trace.csv

clean:
	rm -rf build
