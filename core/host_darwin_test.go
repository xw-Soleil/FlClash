package core

import (
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/metacubex/mihomo/tunnel"
	"golang.org/x/sys/unix"
)

func hostChild(t *testing.T, home, role string) *exec.Cmd {
	t.Helper()
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(self, "-test.run=^TestHostLossChild$")
	cmd.Env = append(os.Environ(), "FLCLASH_HOST_TEST_ROLE="+role, "FLCLASH_HOST_TEST_HOME="+home)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd
}

func hostMarker(t *testing.T, home, state string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(home, state), nil, 0600); err != nil {
		t.Fatal(err)
	}
}

func waitHostMarker(t *testing.T, home, state string) {
	t.Helper()
	eventually(t, "missing guard state "+state, func() bool {
		_, err := os.Stat(filepath.Join(home, state))
		return err == nil
	})
}

func lockTestGUI(t *testing.T, home string) {
	t.Helper()
	file, err := os.Create(filepath.Join(home, "FlClash.lock"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { file.Close() })
	if err := unix.FcntlFlock(file.Fd(), unix.F_SETLK, &unix.Flock_t{Type: unix.F_WRLCK}); err != nil {
		t.Fatal(err)
	}
}

func TestHostLossChild(t *testing.T) {
	home := os.Getenv("FLCLASH_HOST_TEST_HOME")
	role := os.Getenv("FLCLASH_HOST_TEST_ROLE")
	if home == "" || role == "" {
		t.Skip("only run as subprocess")
	}
	time.AfterFunc(12*time.Second, func() { os.Exit(9) })
	if role == "host" {
		lockTestGUI(t, home)
		worker := hostChild(t, home, "old")
		worker.Stderr = nil
		input, err := worker.StdinPipe()
		if err != nil {
			t.Fatal(err)
		}
		defer input.Close()
		logs, err := worker.StderrPipe()
		if err != nil {
			t.Fatal(err)
		}
		defer logs.Close()
		if err := worker.Start(); err != nil {
			t.Fatal(err)
		}
		waitHostMarker(t, home, "active")
		// Drop the lock, IPC and stderr concurrently, as on a GUI crash.
		os.Exit(0)
	}

	trackDesktopHost()
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	if role == "new" {
		if _, err := os.Stat(filepath.Join(home, "released")); err != nil {
			t.Fatal("claimed home before the old Core finished shutting down")
		}
		return
	}

	tunnel.OnRunning()
	setRunning(true)
	setHostGuard(true)
	newPipeTracker(t)
	hostMarker(t, home, "active")
	done := make(chan struct{})
	go func() {
		defer close(done)
		serve(os.Stdin)
	}()
	select {
	case <-done:
		t.Fatal("returned immediately after losing host")
	case <-hostContext().Done():
	}
	if _, err := os.Stderr.WriteString("closed host log pipe\n"); !errors.Is(err, unix.EPIPE) {
		t.Fatalf("unexpected stderr result: %v", err)
	}
	eventually(t, "old connections survived", func() bool { return handleGetConnectionCount() == 0 })
	handleStartListener()
	if err := handleSetupConfig(&SetupParams{}); !errors.Is(err, errNotInitialized) {
		t.Fatalf("late setup accepted: %v", err)
	}
	if !hostLost() || isRunning.Load() || !isInit.Load() || tunnel.Status() != tunnel.Suspend {
		t.Fatal("lost host did not suspend")
	}
	newPipeTracker(t)
	eventually(t, "late connection survived", func() bool { return handleGetConnectionCount() == 0 })
	hostMarker(t, home, "paused")
	<-done
	if isInit.Load() {
		t.Fatal("did not finish shutdown")
	}
	hostMarker(t, home, "released")
}

func TestHostLossSuspendsUntilNewCoreClaimsHome(t *testing.T) {
	home := t.TempDir()
	if err := hostChild(t, home, "host").Run(); err != nil {
		t.Fatal(err)
	}
	waitHostMarker(t, home, "paused")
	lockTestGUI(t, home)
	hostMarker(t, home, ".core-handoff.lock")
	time.Sleep(3 * hostPoll)
	fd, err := unix.Open(home, unix.O_DIRECTORY|unix.O_RDONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(fd)
	if err := unix.Flock(fd, unix.LOCK_EX|unix.LOCK_NB); !errors.Is(err, unix.EWOULDBLOCK) {
		t.Fatalf("reopening a GUI without a new Core released the directory: %v", err)
	}
	if err := hostChild(t, home, "new").Run(); err != nil {
		t.Fatal(err)
	}
}

func TestHostLossOnlyForGuardedRunningCoreWithDeadParent(t *testing.T) {
	home := &coreHome{fd: -1}
	previous := desktopHome.Swap(home)
	defer desktopHome.Store(previous)
	parent := desktopParent
	defer func() { desktopParent = parent }()
	defer guardEnabled.Store(guardEnabled.Load())
	defer isInit.Store(isInit.Load())
	defer isRunning.Store(isRunning.Load())

	for _, state := range []struct{ ready, running, guard, live bool }{
		{false, true, true, false},
		{true, false, true, false},
		{true, true, false, false},
		{true, true, true, true},
	} {
		desktopParent = -1
		if state.live {
			desktopParent = os.Getppid()
		}
		isInit.Store(state.ready)
		isRunning.Store(state.running)
		setHostGuard(state.guard)
		waitOnHostLoss()
		if hostLost() {
			t.Fatalf("entered protection for %+v", state)
		}
	}
}

func TestHostLossLeaseDeadlineAndLockSafety(t *testing.T) {
	dir := t.TempDir()
	file, err := os.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	home := &coreHome{fd: int(file.Fd())}
	hostMarker(t, dir, "regular")
	if err := os.Symlink("regular", filepath.Join(dir, "sym")); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(filepath.Join(dir, "regular"), filepath.Join(dir, "hard")); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"sym", "hard", ".", "missing"} {
		if fd := home.openLock(path); fd >= 0 {
			unix.Close(fd)
			t.Fatalf("accepted unsafe lock %s", path)
		}
	}
	start := time.Now()
	home.waitForReplacement(start, 2*hostPoll)
	if elapsed := time.Since(start); elapsed < 2*hostPoll || elapsed > time.Second {
		t.Fatalf("unbounded or premature exit: %v", elapsed)
	}
}

func TestHostLossGuardWireFlag(t *testing.T) {
	var setup SetupParams
	if err := json.Unmarshal([]byte(`{"ai-guard":true}`), &setup); err != nil || !setup.AIGuard {
		t.Fatalf("guard flag not read: %v", err)
	}
}
