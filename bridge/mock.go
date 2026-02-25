package main

import (
	"fmt"
	"io"
	"log"
	"math/rand"
	"net"
	"os"
	"time"
)

const socketPath = "/tmp/grainfather.sock"

func main() {
	rand.Seed(time.Now().UnixNano())

	os.Remove(socketPath)

	l, err := net.Listen("unix", socketPath)
	if err != nil {
		log.Fatal("listen error:", err)
	}
	defer l.Close()

	fmt.Println("Mock bridge listening on", socketPath)

	conn, err := l.Accept()
	if err != nil {
		log.Fatal("accept error:", err)
	}
	defer conn.Close()

	fmt.Println("Client connected")

	data, err := os.ReadFile("prepend.bin")
	if err != nil {
		log.Fatal("failed to read raw_capture.bin:", err)
	}

	go func() {
		buf := make([]byte, 4096)
		for {
			n, err := conn.Read(buf)
			if err != nil {
				if err == io.EOF {
					fmt.Println("Client disconnected")
					os.Exit(0)
				}
				log.Println("read error:", err)
				return
			}
			fmt.Printf("RECV (%d bytes): %x\n", n, buf[:n])
		}
	}()

	readIndex := 0
	total := 0
	for {
		remaining := len(data) - readIndex

		chunkSize := min(rand.Intn(63)+2, remaining)
		chunk := data[readIndex : readIndex+chunkSize]

		if len(chunk) == 0 {
			readIndex = 0
			continue
		}

		_, err := conn.Write(chunk)
		if err != nil {
			log.Println("write error:", err)
			return
		}

		fmt.Printf("SENT (%d bytes, %d total)\n", chunkSize, total)

		total += chunkSize
		readIndex += chunkSize

		// Random interval between 200–1000ms
		delay := time.Duration(rand.Intn(800)+200) * time.Millisecond
		time.Sleep(delay)
	}
}
