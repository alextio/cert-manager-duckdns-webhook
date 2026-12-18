// Command fakeduckdns stands in for DuckDNS's update API in the end-to-end
// test. It records every update and answers like DuckDNS: "OK" for the good
// token, "KO" for any other token or for the domain "rejected".
package main

import (
	"encoding/json"
	"flag"
	"log"
	"net/http"
	"sync"
	"time"
)

type update struct {
	Domains string `json:"domains"`
	TXT     string `json:"txt"`
	Clear   string `json:"clear"`
	Token   string `json:"token"`
}

type server struct {
	token   string
	mu      sync.Mutex
	updates []update
}

func (s *server) update(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	u := update{Domains: q.Get("domains"), TXT: q.Get("txt"), Clear: q.Get("clear"), Token: q.Get("token")}
	s.mu.Lock()
	s.updates = append(s.updates, u)
	s.mu.Unlock()

	if u.Token != s.token || u.Domains == "rejected" {
		_, _ = w.Write([]byte("KO"))
		return
	}
	_, _ = w.Write([]byte("OK\n\n\nUPDATED"))
}

func (s *server) list(w http.ResponseWriter, _ *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(append([]update{}, s.updates...))
}

func main() {
	addr := flag.String("addr", ":8080", "listen address")
	token := flag.String("token", "good-token", "the token DuckDNS accepts")
	flag.Parse()

	s := &server{token: *token}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /update", s.update)
	mux.HandleFunc("GET /updates", s.list)
	srv := &http.Server{Addr: *addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	log.Fatal(srv.ListenAndServe())
}
