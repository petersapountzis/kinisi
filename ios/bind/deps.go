// Package iosbind pins the Go bridge and the gomobile runtime separately from the web build.
package iosbind

import (
	_ "github.com/petersapountzis/kinisi/mobile"
	_ "golang.org/x/mobile/bind"
)
