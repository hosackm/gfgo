package grainfather

import (
	"fmt"
	"net"
	"sync"
)

const ReadSize = 17

type GrainFather struct {
	Conn  net.Conn
	State *Device

	numMessagesRead int
	isRunning       bool
	mu              sync.Mutex
}

func NewGrainFather(conn net.Conn) *GrainFather {
	return &GrainFather{Conn: conn, State: &Device{}, isRunning: false, numMessagesRead: 0}
}

func (gf *GrainFather) Start() {
	defer gf.mu.Unlock()
	gf.mu.Lock()

	if gf.isRunning {
		return
	}

	gf.isRunning = true
	go func() {
		for msg := range gf.Stream() {
			if !gf.isRunning {
				return
			}

			if msg == nil {
				continue
			}

			func() {
				defer gf.mu.Unlock()
				gf.mu.Lock()
				gf.numMessagesRead++
				msg.Update(gf.State)
			}()
		}
	}()
}

func (gf *GrainFather) Stop() {
	defer gf.mu.Unlock()
	gf.mu.Lock()
	gf.isRunning = false
}

func (gf *GrainFather) Stream() <-chan Notification {
	ch := make(chan Notification)
	buf := make([]byte, 4096)

	go func() {
		defer close(ch)

		var offset int

		for {
			n, err := gf.Conn.Read(buf[offset:])
			if err != nil {
				fmt.Println("error reading from TCP connection")
				return
			}

			if n == 0 {
				return
			}

			offset += n
			for offset >= ReadSize {
				var n Notification

				switch buf[0] {
				case 'X':
					n = &ThermometerNotification{}
				case 'T':
					n = &TimerNotification{}
				case 'Y':
					n = &StageNotification{}
				case 'W':
					n = &MashNotification{}
				case 'C':
					n = &BoilNotification{}
				default:
					buf = buf[1:]
					offset--
					continue
				}

				n.Scan(string(buf[:ReadSize]))
				ch <- n

				copy(buf, buf[ReadSize:])
				offset -= ReadSize
			}
		}
	}()

	return ch
}

type Device struct {
	// X message
	TargetTemp  float64
	CurrentTemp float64

	// T message
	TimerActive bool
	MinutesLeft int
	SecondsLeft int
	TimerTotal  int

	// Y message
	HeatOn          bool
	PumpOn          bool
	AutoMode        bool
	RampActive      bool
	InteractionMode bool
	InteractionCode int
	StageNumber     int
	DelayedHeatMode bool

	// W message
	PowerPercent         int
	TimerPaused          bool
	StepMashMode         bool
	RecipeInterrupted    bool
	ManualPowerMode      bool
	SpargeAlertDisplayed bool

	// C message
	BoilTemp float64
}

func (gf *GrainFather) Display() {
	defer gf.mu.Unlock()
	gf.mu.Lock()

	if gf.numMessagesRead == 0 {
		fmt.Println("Awaiting first message")
		return
	}

	d := gf.State

	fmt.Println("====== Grainfather Status ======")
	fmt.Printf("Temp: %.1f°C (target %.1f°C)\n", d.CurrentTemp, d.TargetTemp)
	fmt.Printf("Boil Temp: %.1f°C\n", d.BoilTemp)

	fmt.Printf("Heat: %v\n", d.HeatOn)
	fmt.Printf("Power Output: %d%%\n", d.PowerPercent)
	fmt.Printf("Pump: %v\n", d.PumpOn)

	fmt.Printf("Timer: active=%v paused=%v %02d:%02d\n",
		d.TimerActive,
		d.TimerPaused,
		d.MinutesLeft,
		d.SecondsLeft,
	)

	fmt.Printf("Stage: %d Auto=%v Ramp=%v\n",
		d.StageNumber,
		d.AutoMode,
		d.RampActive,
	)

	fmt.Printf("ManualMode=%v Interrupted=%v DelayedHeat=%v\n",
		d.ManualPowerMode,
		d.RecipeInterrupted,
		d.DelayedHeatMode,
	)

	fmt.Println("================================")
}
