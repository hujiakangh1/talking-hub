//go:build ignore

// A mail server for windows-test.ps1: TLS on port 465, STARTTLS on 2587. It
// accepts one account, only over TLS, and saves each mail as a file in the
// folder given as its argument, next to its certificate (ca.crt).
package main

import (
	"bufio"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"fmt"
	"log"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	account  = "alerts@example.com"
	password = "p@ss #1"
)

func main() {
	dir := os.Args[1]
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		log.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "localhost"},
		DNSNames:              []string{"localhost"},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(24 * time.Hour),
		IsCA:                  true,
		BasicConstraintsValid: true,
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		log.Fatal(err)
	}
	config := &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}}

	secure, err := tls.Listen("tcp", ":465", config)
	if err != nil {
		log.Fatal(err)
	}
	plain, err := net.Listen("tcp", ":2587")
	if err != nil {
		log.Fatal(err)
	}
	// Written last: the test waits for this file.
	certificate := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	if err := os.WriteFile(filepath.Join(dir, "ca.crt"), certificate, 0o600); err != nil {
		log.Fatal(err)
	}
	go accept(secure, nil, dir)
	accept(plain, config, dir)
}

func accept(listener net.Listener, startTLS *tls.Config, dir string) {
	for {
		conn, err := listener.Accept()
		if err != nil {
			log.Fatal(err)
		}
		go serve(conn, startTLS, dir)
	}
}

// serve handles one connection; startTLS is nil when it already uses TLS.
func serve(conn net.Conn, startTLS *tls.Config, dir string) {
	defer func() { conn.Close() }()
	reader := bufio.NewReader(conn)
	readLine := func() (string, error) {
		line, err := reader.ReadString('\n')
		return strings.TrimRight(line, "\r\n"), err
	}
	signedIn := false
	fmt.Fprint(conn, "220 test\r\n")
	for {
		line, err := readLine()
		if err != nil {
			return
		}
		switch command := strings.ToUpper(line); {
		case strings.HasPrefix(command, "EHLO"):
			if startTLS != nil {
				fmt.Fprint(conn, "250-test\r\n250 STARTTLS\r\n")
			} else {
				fmt.Fprint(conn, "250-test\r\n250 AUTH PLAIN LOGIN\r\n")
			}
		case command == "STARTTLS" && startTLS != nil:
			fmt.Fprint(conn, "220 go ahead\r\n")
			conn = tls.Server(conn, startTLS)
			reader = bufio.NewReader(conn)
			startTLS = nil
		case command == "AUTH LOGIN" && startTLS == nil:
			fmt.Fprint(conn, "334 VXNlcm5hbWU6\r\n")
			user, _ := readLine()
			fmt.Fprint(conn, "334 UGFzc3dvcmQ6\r\n")
			secret, _ := readLine()
			signedIn = user == base64.StdEncoding.EncodeToString([]byte(account)) &&
				secret == base64.StdEncoding.EncodeToString([]byte(password))
			if !signedIn {
				fmt.Fprint(conn, "535 wrong account or password\r\n")
				return
			}
			fmt.Fprint(conn, "235 ok\r\n")
		case !signedIn:
			fmt.Fprint(conn, "530 sign in first\r\n")
		case command == "DATA":
			fmt.Fprint(conn, "354 go ahead\r\n")
			var mail strings.Builder
			for {
				line, err := readLine()
				if err != nil {
					return
				}
				if line == "." {
					break
				}
				mail.WriteString(line + "\r\n")
			}
			name := filepath.Join(dir, fmt.Sprintf("%d.eml", time.Now().UnixNano()))
			if err := os.WriteFile(name, []byte(mail.String()), 0o600); err != nil {
				log.Fatal(err)
			}
			fmt.Fprint(conn, "250 saved\r\n")
		default:
			fmt.Fprint(conn, "250 ok\r\n")
		}
	}
}
