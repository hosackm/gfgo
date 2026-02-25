BINDIR := bin

bridge: bridge/bridge.swift
		mkdir -p ${BINDIR}
		swiftc -parse-as-library $^ -framework CoreBluetooth -framework Network -o bin/$@

.PHONY: bridge
