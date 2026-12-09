//go:build !linux && !darwin && !freebsd && !openbsd && !netbsd && !dragonfly

package main

import (
	"errors"
	"os"
)

func lockDatabase(path string) (*os.File, error) {
	return nil, errors.New("database locking unsupported on this platform")
}
