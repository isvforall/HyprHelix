LUA ?= lua

.PHONY: test
test:
	$(LUA) spec/run.lua

# Run a subset:  make test-only FILTER="motions"
.PHONY: test-only
test-only:
	$(LUA) spec/run.lua "$(FILTER)"
