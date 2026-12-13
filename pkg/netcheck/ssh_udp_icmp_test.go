package netcheck

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"fmt"
	"net"
	"os"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
)

// sshServer starts an SSH server that refuses every authentication and
// returns its address and the fingerprint of its host key.
func sshServer(t *testing.T) (string, string) {
	t.Helper()
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	config := &ssh.ServerConfig{PasswordCallback: func(ssh.ConnMetadata, []byte) (*ssh.Permissions, error) { return nil, errors.New("denied") }}
	config.AddHostKey(signer)
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer func() { _ = c.Close() }()
				if sc, _, _, err := ssh.NewServerConn(c, config); err == nil {
					_ = sc.Close()
				}
			}()
		}
	}()
	return l.Addr().String(), ssh.FingerprintSHA256(signer.PublicKey())
}

// NC-11
func TestSSH(t *testing.T) {
	addr, fingerprint := sshServer(t)
	r := runOne(t, SSH, addr)
	wantPassed(t, r)
	if r.Detail.SSHHostKey != fingerprint || !strings.HasPrefix(r.Detail.SSHHostKey, "SHA256:") {
		t.Errorf("fingerprint %q, want %q", r.Detail.SSHHostKey, fingerprint)
	}
	if !strings.HasPrefix(r.Detail.SSHBanner, "SSH-2.0-") {
		t.Errorf("banner %q", r.Detail.SSHBanner)
	}
	wantFailed(t, runOne(t, SSH, listener(t)))
	wantFailed(t, runOne(t, SSH, closedPort(t)))
}

// AUD-07: cancelling ctx interrupts an SSH handshake against a silent peer promptly.
func TestSSHCancelReturnsPromptly(t *testing.T) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	t.Cleanup(func() { close(done); _ = l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() { <-done; _ = c.Close() }()
		}
	}()
	ctx, cancel := context.WithCancel(t.Context())
	go func() { time.Sleep(50 * time.Millisecond); cancel() }()
	start := time.Now()
	r := RunCheck(ctx, Check{Address: l.Addr().String(), Protocol: SSH, Retries: 1, Timeout: Duration(2 * time.Second)})
	if took := time.Since(start); took > 500*time.Millisecond {
		t.Fatalf("SSH check took %v after cancellation", took)
	}
	if r.Status != Skipped || !errors.Is(r.Err, context.Canceled) {
		t.Fatalf("got %s (%v), want skipped/canceled", r.Status, r.Err)
	}
}

// NC-12
func TestUDP(t *testing.T) {
	grace := WithDefaults(func() Defaults { d := DefaultDefaults(); d.UDPGrace = Duration(100 * time.Millisecond); return d }())
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = pc.Close() })
	wantPassed(t, runOne(t, UDP, pc.LocalAddr().String(), grace))

	gone, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := gone.LocalAddr().String()
	_ = gone.Close()
	wantFailed(t, runOne(t, UDP, addr, grace)) // the host answers ICMP port unreachable
}

// AUD-08: a UDP check whose attempt timeout expires or whose context is
// cancelled before UDPGrace must not report Passed.
func TestUDPTimeoutAndCancelDoNotPass(t *testing.T) {
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = pc.Close() })

	d := DefaultDefaults()
	d.UDPGrace = Duration(200 * time.Millisecond)
	r := RunCheck(t.Context(), Check{Address: pc.LocalAddr().String(), Protocol: UDP, Retries: 1, Timeout: Duration(30 * time.Millisecond)}, WithDefaults(d))
	if r.Status != Failed || !errors.Is(r.Err, context.DeadlineExceeded) {
		t.Fatalf("timeout before UDPGrace: got %s (%v), want failed/DeadlineExceeded", r.Status, r.Err)
	}

	d.UDPGrace = Duration(2 * time.Second)
	ctx, cancel := context.WithCancel(t.Context())
	go func() { time.Sleep(50 * time.Millisecond); cancel() }()
	start := time.Now()
	r = RunCheck(ctx, Check{Address: pc.LocalAddr().String(), Protocol: UDP, Retries: 1, Timeout: Duration(2 * time.Second)}, WithDefaults(d))
	if took := time.Since(start); took > 500*time.Millisecond {
		t.Fatalf("UDP check took %v after cancellation", took)
	}
	if r.Status != Skipped || !errors.Is(r.Err, context.Canceled) {
		t.Fatalf("cancel during UDPGrace: got %s (%v), want skipped/Canceled", r.Status, r.Err)
	}
}

// NC-09: the result depends on whether the host lets us send ICMP.
func TestICMP(t *testing.T) {
	r := runOne(t, ICMP, "127.0.0.1")
	if r.Status != Passed {
		t.Skipf("no ICMP on this host (%v): needs cap_net_raw or net.ipv4.ping_group_range", r.Err)
	}
	if r.Detail.PacketsRecv < 1 || r.Detail.PacketsSent < r.Detail.PacketsRecv {
		t.Errorf("%+v", r.Detail)
	}
}

func TestICMPFailures(t *testing.T) {
	d := DefaultDefaults()
	d.Ping.Count = 1
	d.Ping.Privileged = os.Geteuid() == 0 // raw sockets as root: the loss case is then exercised
	r := RunCheck(t.Context(), Check{Address: "192.0.2.1", Protocol: ICMP, Retries: 1, Timeout: Duration(300 * time.Millisecond)}, WithDefaults(d))
	wantFailed(t, r)
	// 100% loss is reported as loss, not as the check's deadline, when the
	// host lets us send ICMP at all
	if r.Detail.PacketsSent > 0 && !strings.Contains(r.Err.Error(), "loss") {
		t.Errorf("no reply: got %q, want a message about loss", r.Err)
	}
	wantFailed(t, runOne(t, ICMP, "no-such-host.invalid")) // a bad address is an error, not a panic
}

func TestPingError(t *testing.T) {
	other := errors.New("permission denied")
	for _, c := range []struct {
		err  error
		sent int
		want error
	}{
		{nil, 1, nil},
		{context.DeadlineExceeded, 2, nil}, // judged by the replies
		{fmt.Errorf("run: %w", context.DeadlineExceeded), 1, nil}, // wrapped
		{context.DeadlineExceeded, 0, context.DeadlineExceeded},   // nothing sent: an error
		{context.Canceled, 3, context.Canceled},                   // cancelled: an error
		{other, 1, other},
	} {
		if got := pingError(c.err, c.sent); !errors.Is(got, c.want) || (c.want == nil) != (got == nil) {
			t.Errorf("pingError(%v, %d) = %v, want %v", c.err, c.sent, got, c.want)
		}
	}
}
