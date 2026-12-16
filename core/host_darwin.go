package core

import (
	"context"
	"errors"
	"os"
	"os/signal"
	"sync/atomic"
	"time"

	"github.com/metacubex/mihomo/tunnel"
	"golang.org/x/sys/unix"
)

const (
	hostGrace = 30 * time.Second
	hostPoll  = 50 * time.Millisecond
)

type coreHome struct {
	path string
	fd   int
}

var (
	desktopParent             int
	desktopHome               atomic.Pointer[coreHome]
	guardEnabled              atomic.Bool
	guardPaused               atomic.Bool
	desktopCtx, cancelDesktop = context.WithCancel(context.Background())
)

func trackDesktopHost() {
	signal.Ignore(unix.SIGPIPE)
	desktopParent = os.Getppid()
}

func setHostGuard(enabled bool)    { guardEnabled.Store(enabled) }
func hostLost() bool               { return guardPaused.Load() }
func hostContext() context.Context { return desktopCtx }

// Keep the lease until process exit, including while sing-tun restores routes.
func claimCoreHome(path string) error {
	if desktopParent == 0 {
		return nil
	}
	if home := desktopHome.Load(); home != nil {
		if home.path != path || hostLost() {
			return errNotInitialized
		}
		return nil
	}
	fd, err := unix.Open(path, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0)
	if err != nil {
		return err
	}
	home := &coreHome{path: path, fd: fd}
	var stat unix.Stat_t
	if unix.Fstat(fd, &stat) != nil || int(stat.Uid) != realUid {
		unix.Close(fd)
		return errors.New("core home is not owned by this user")
	}
	if err := home.claim(desktopParent); err != nil {
		unix.Close(fd)
		return err
	}
	desktopHome.Store(home)
	return nil
}

func (home *coreHome) claim(parent int) error {
	started := time.Now()
	request := -1
	for {
		if parent <= 1 || parent != os.Getppid() {
			return errNotInitialized
		}
		err := unix.Flock(home.fd, unix.LOCK_EX|unix.LOCK_NB)
		if !errors.Is(err, unix.EWOULDBLOCK) {
			return err
		}
		if request < 0 {
			request = home.openLock(".core-handoff.lock")
			if request >= 0 {
				defer unix.Close(request)
				lock := unix.Flock_t{Type: unix.F_RDLCK}
				if err := unix.FcntlFlock(uintptr(request), unix.F_SETLK, &lock); err != nil {
					return err
				}
			}
		}
		if time.Since(started) > hostGrace+time.Second {
			return errors.New("core home is already in use")
		}
		time.Sleep(hostPoll)
	}
}

func (home *coreHome) openLock(name string) int {
	fd, err := unix.Openat(home.fd, name, unix.O_CLOEXEC|unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_NONBLOCK, 0)
	if err != nil {
		return -1
	}
	var stat unix.Stat_t
	if unix.Fstat(fd, &stat) != nil || int(stat.Uid) != realUid || stat.Mode&unix.S_IFMT != unix.S_IFREG || stat.Nlink != 1 {
		unix.Close(fd)
		return -1
	}
	return fd
}

func (home *coreHome) lockOwner(name string, kind int16) int {
	fd := home.openLock(name)
	if fd < 0 {
		return 0
	}
	defer unix.Close(fd)
	lock := unix.Flock_t{Type: unix.F_WRLCK}
	if unix.FcntlFlock(uintptr(fd), unix.F_GETLK, &lock) != nil || lock.Type != kind {
		return 0
	}
	return int(lock.Pid)
}

// Reopening a window alone is insufficient: wait for its new Core to be
// blocked at core.init, before either process can touch the other's TUN.
func (home *coreHome) replacementReady(parent int) bool {
	next := home.lockOwner(".core-handoff.lock", unix.F_RDLCK)
	if next <= 1 {
		return false
	}
	gui := home.lockOwner("FlClash.lock", unix.F_WRLCK)
	if gui <= 1 || gui == parent {
		return false
	}
	proc, err := unix.SysctlKinfoProc("kern.proc.pid", next)
	return err == nil && int(proc.Eproc.Ppid) == gui && int(proc.Eproc.Pcred.P_ruid) == realUid
}

func waitOnHostLoss() {
	home := desktopHome.Load()
	if home == nil || !guardEnabled.Load() || !isInit.Load() || !isRunning.Load() {
		return
	}
	started := time.Now()
	// EOF can precede reparenting. A live GUI closing IPC is restarting us.
	for os.Getppid() == desktopParent {
		if time.Since(started) >= 200*time.Millisecond {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	if !guardEnabled.Load() || !isRunning.Load() {
		return
	}

	// Cleanup, a stuck config reload or a stalled filesystem must not leave
	// the privileged Core behind. The directory lock dies with the process.
	time.AfterFunc(hostGrace-time.Since(started), func() { os.Exit(1) })
	guardPaused.Store(true)
	tunnel.OnSuspend()
	isRunning.Store(false)
	cancelDesktop()
	done := make(chan struct{})
	defer close(done)
	go drainHostConnections(done)
	go func() {
		configMu.Lock()
		defer configMu.Unlock()
		tunnel.OnSuspend()
		setRunning(false)
		chainFor(currentConfig).stop()
		stopRouteWatch()
		bumpRouteEpoch()
	}()
	home.waitForReplacement(started, hostGrace-exitCleanupTimeout)
}

// An outbound dial begun before suspension can join the tracker set later.
func drainHostConnections(done <-chan struct{}) {
	tick := time.NewTicker(2 * hostPoll)
	defer tick.Stop()
	for {
		handleCloseConnections()
		select {
		case <-done:
			return
		case <-tick.C:
		}
	}
}

func (home *coreHome) waitForReplacement(started time.Time, budget time.Duration) {
	for time.Since(started) < budget && time.Since(started.Round(0)) < budget {
		if home.replacementReady(desktopParent) {
			return
		}
		time.Sleep(hostPoll)
	}
}
