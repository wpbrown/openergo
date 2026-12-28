PREFIX ?= /usr/local
export PREFIX DESTDIR

.PHONY: all build stage install

all: build

build stage install:
	./packaging/linux/$@.sh
