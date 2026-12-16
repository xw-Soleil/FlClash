//go:build !darwin

package core

import "context"

func trackDesktopHost()            {}
func claimCoreHome(string) error   { return nil }
func setHostGuard(bool)            {}
func hostLost() bool               { return false }
func hostContext() context.Context { return context.Background() }
func waitOnHostLoss()              {}
