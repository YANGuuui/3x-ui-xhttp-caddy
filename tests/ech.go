// Verify an ECH handshake against the temporary Caddy server. Go 1.23+.
package main

import (
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"fmt"
	"net"
	"os"
	"time"
)

func main() {
	roots := x509.NewCertPool()
	cert, err := os.ReadFile("node.crt")
	if err != nil || !roots.AppendCertsFromPEM(cert) {
		panic("invalid test certificate")
	}
	list, err := base64.StdEncoding.DecodeString(os.Args[1])
	if err != nil {
		panic(err)
	}
	conn, err := tls.DialWithDialer(&net.Dialer{Timeout: 8 * time.Second}, "tcp", "127.0.0.1:36443", &tls.Config{
		ServerName:                     "node.example.com",
		MinVersion:                     tls.VersionTLS13,
		RootCAs:                        roots,
		EncryptedClientHelloConfigList: list,
	})
	if err != nil {
		panic(err)
	}
	defer conn.Close()
	if !conn.ConnectionState().ECHAccepted {
		panic("Caddy did not accept ECH")
	}
	fmt.Println("ECH handshake OK")
}
