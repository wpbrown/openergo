PREFIX ?= /usr/local
export PREFIX DESTDIR

.PHONY: all build stage install

all: build

# Each target is the script of the same name in packaging/linux/.
build stage install:
	./packaging/linux/$@.sh
