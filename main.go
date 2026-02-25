package main

import (
	"fmt"
	"log"
	"net"
	"time"

	"github.com/hosackm/gfgo/grainfather"
)

const WriteFrameSize = 19
const ReadFrameSize = 17
const CaptureLength = 1024 * 10

func main() {
	// conn, err := net.Dial("tcp", "127.0.0.1:9000")
	conn, err := net.Dial("unix", "/tmp/grainfather.sock")
	if err != nil {
		log.Fatal(err)
	}

	gf := grainfather.NewGrainFather(conn)
	gf.Start()

	after := time.After(time.Second * 500)
	t := time.NewTicker(time.Millisecond * 100)

	for {
		select {
		case <-after:
			fmt.Println("stopping after 500 seconds")
			gf.Stop()
			return
		case <-t.C:
			gf.Display()
		}
	}
}
