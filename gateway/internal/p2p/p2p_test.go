package p2p

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"io"
	"net"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
)

// echoServer fa le veci della porta dei telefoni: rimanda ogni byte.
func echoServer(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { _, _ = io.Copy(c, c); _ = c.Close() }()
		}
	}()
	return ln.Addr().String()
}

// offerer è il telefono: un'offerta completa con un canale «a».
func offerer(t *testing.T) (*webrtc.PeerConnection, *webrtc.DataChannel, string) {
	t.Helper()
	se := webrtc.SettingEngine{}
	se.DetachDataChannels()
	se.SetIncludeLoopbackCandidate(true)
	api := webrtc.NewAPI(webrtc.WithSettingEngine(se))
	pc, err := api.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = pc.Close() })
	dc, err := pc.CreateDataChannel("a", nil)
	if err != nil {
		t.Fatal(err)
	}
	offer, err := pc.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	gathered := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	<-gathered
	return pc, dc, pc.LocalDescription().SDP
}

func TestAnswerPipesChannelToTarget(t *testing.T) {
	target := echoServer(t)
	a := NewAnswerer(Config{Target: target, IncludeLoopback: true})
	t.Cleanup(a.CloseAll)

	pc, dc, offer := offerer(t)
	opened := make(chan io.ReadWriteCloser, 1)
	dc.OnOpen(func() {
		raw, err := dc.Detach()
		if err != nil {
			t.Error(err)
			return
		}
		opened <- raw
	})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	answer, err := a.Answer(ctx, "phone1", offer)
	if err != nil {
		t.Fatal(err)
	}
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}); err != nil {
		t.Fatal(err)
	}
	var ch io.ReadWriteCloser
	select {
	case ch = <-opened:
	case <-time.After(10 * time.Second):
		t.Fatal("il canale non si è aperto")
	}

	// 200 KiB in pezzi da 16 KiB, come fa il telefono, e indietro uguali.
	want := make([]byte, 200<<10)
	_, _ = rand.Read(want)
	go func() {
		for off := 0; off < len(want); off += 16 << 10 {
			end := min(off+16<<10, len(want))
			if _, err := ch.Write(want[off:end]); err != nil {
				return
			}
		}
	}()
	got := make([]byte, 0, len(want))
	buf := make([]byte, 64<<10)
	deadline := time.After(10 * time.Second)
	for len(got) < len(want) {
		type res struct {
			n   int
			err error
		}
		r := make(chan res, 1)
		go func() { n, err := ch.Read(buf); r <- res{n, err} }()
		select {
		case x := <-r:
			if x.err != nil {
				t.Fatalf("letti %d byte: %v", len(got), x.err)
			}
			got = append(got, buf[:x.n]...)
		case <-deadline:
			t.Fatalf("letti %d byte su %d", len(got), len(want))
		}
	}
	if !bytes.Equal(got, want) {
		t.Fatal("i byte tornati sono diversi")
	}
	if a.Peers() != 1 {
		t.Fatalf("peers = %d", a.Peers())
	}
	a.Close("phone1")
	if a.Peers() != 0 {
		t.Fatalf("peers dopo Close = %d", a.Peers())
	}
}

func TestAnswerRefusals(t *testing.T) {
	a := NewAnswerer(Config{Target: "127.0.0.1:1", IncludeLoopback: true})
	t.Cleanup(a.CloseAll)
	ctx := context.Background()
	if _, err := a.Answer(ctx, "../x", "v=0"); err != ErrBadID {
		t.Fatalf("id storto: %v", err)
	}
	if _, err := a.Answer(ctx, "ok", strings.Repeat("a", MaxOfferBytes+1)); err != ErrTooLarge {
		t.Fatalf("offerta enorme: %v", err)
	}
	if _, err := a.Answer(ctx, "ok", "non è un sdp"); err == nil {
		t.Fatal("un'offerta storta deve fallire")
	}
	if a.Peers() != 0 {
		t.Fatalf("un'offerta fallita resta: %d", a.Peers())
	}
}

func TestAnswerCapsPeers(t *testing.T) {
	a := NewAnswerer(Config{Target: "127.0.0.1:1", IncludeLoopback: true})
	t.Cleanup(a.CloseAll)
	a.mu.Lock()
	for i := range MaxPeers {
		pc, err := a.api.NewPeerConnection(webrtc.Configuration{})
		if err != nil {
			a.mu.Unlock()
			t.Fatal(err)
		}
		a.peers[string(rune('a'+i))] = pc
	}
	a.mu.Unlock()
	if _, err := a.Answer(context.Background(), "uno-di-troppo", "v=0"); err != ErrTooMany {
		t.Fatalf("oltre il tetto: %v", err)
	}
}

// Run: un'offerta dentro, una risposta fuori; stdin chiuso = fine.
func TestRunAnswersOverLines(t *testing.T) {
	target := echoServer(t)
	_, _, offer := offerer(t)
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	done := make(chan error, 1)
	go func() {
		done <- Run(context.Background(), inR, outW, Config{Target: target, IncludeLoopback: true})
		_ = outW.Close()
	}()
	var lines []Message
	var mu sync.Mutex
	gotAnswer := make(chan struct{})
	go func() {
		dec := json.NewDecoder(outR)
		for {
			var m Message
			if err := dec.Decode(&m); err != nil {
				return
			}
			mu.Lock()
			lines = append(lines, m)
			mu.Unlock()
			if m.T == "answer" {
				close(gotAnswer)
			}
		}
	}()
	enc := json.NewEncoder(inW)
	_ = enc.Encode(Message{T: "bogus"})
	_ = enc.Encode(Message{T: "offer", ID: "p", SDP: offer})
	select {
	case <-gotAnswer:
	case <-time.After(10 * time.Second):
		t.Fatal("nessuna risposta")
	}
	_ = inW.Close()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("Run non esce con stdin chiuso")
	}
	mu.Lock()
	defer mu.Unlock()
	if lines[0].T != "error" {
		t.Fatalf("un tipo sconosciuto: %+v", lines[0])
	}
}

// Il canale «boot» serve all'offerta: non apre niente sul computer.
func TestBootChannelIsNotPiped(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	accepted := make(chan struct{}, 4)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			accepted <- struct{}{}
			_ = c.Close()
		}
	}()
	a := NewAnswerer(Config{Target: ln.Addr().String(), IncludeLoopback: true})
	t.Cleanup(a.CloseAll)

	se := webrtc.SettingEngine{}
	se.SetIncludeLoopbackCandidate(true)
	pc, err := webrtc.NewAPI(webrtc.WithSettingEngine(se)).NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = pc.Close() })
	boot, err := pc.CreateDataChannel(BootLabel, nil)
	if err != nil {
		t.Fatal(err)
	}
	opened := make(chan struct{})
	boot.OnOpen(func() { close(opened) })
	offer, _ := pc.CreateOffer(nil)
	gathered := webrtc.GatheringCompletePromise(pc)
	_ = pc.SetLocalDescription(offer)
	<-gathered
	answer, err := a.Answer(context.Background(), "boot", pc.LocalDescription().SDP)
	if err != nil {
		t.Fatal(err)
	}
	_ = pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer})
	select {
	case <-opened:
	case <-time.After(10 * time.Second):
		t.Fatal("boot non si è aperto")
	}
	select {
	case <-accepted:
		t.Fatal("boot ha aperto una connessione verso la porta dei telefoni")
	case <-time.After(500 * time.Millisecond):
	}
}
