; Commodore serial (IEC) bus, controller side, on the 8255A of the IO board.
;
; Layer 1 - bus lines (8255A port A / port B)
; Layer 2 - byte transfer with handshake, EOI and timeouts
; Layer 3 - bus commands: LISTEN, TALK, OPEN, CLOSE, drive status
;
; BASIC LOAD and SAVE, which use these, are in iec_basic.asm
;
; Hardware:
;   PA4 -> 7406 -> ATN     1 = line pulled low, 0 = line released
;   PA5 -> 7406 -> CLK
;   PA6 -> 7406 -> DATA
;   PB5 <- CLK             real line level, 1 = released (high)
;   PB6 <- DATA
;
; All delays are minimum times counted for a 2MHz CPU. At 1MHz they are twice as
; long, which is still inside the bus limits, so the same code works at both
; speeds (JP1 on the CPU board).
;
; Port A is output only as a whole, so PA0-PA3 and PA7 (JP4) are outputs too.
; To change them update IEC_PASH and write it to PA_8255. Don't touch bits 4-6.

; zero page, unused by EhBASIC
IEC_PTR		= $E2		; memory pointer for LOAD/SAVE (word)
IEC_BYTE	= $E4		; byte being sent/received
IEC_BITS	= $E5		; bit counter
IEC_LAST	= $E6		; b7 set = next byte sent is the last one (EOI)
IEC_T0		= $E7		; timeout counter (3 bytes)
IEC_T1		= $E8
IEC_T2		= $E9

; system RAM page
IEC_PASH	= $0620		; copy of what was written to port A
IEC_ST		= $0621		; status, see below
IEC_DEV		= $0622		; device number
IEC_SA		= $0623		; channel (secondary address)
IEC_NLEN	= $0624		; file name length
IEC_IDX		= $0625		; buffer index
IEC_ERR		= $0626		; IEC_ST at the time of failure
IEC_LIMIT	= $0627		; long timeout, 0 = none but CTRL-C ends it
IEC_NAME	= $0640		; file name or drive command
IEC_NMAX	= 64		; maximum name length
IEC_SBUF	= $0680		; drive status message, null terminated
IEC_SMAX	= 63		; maximum message length

; IEC_ST bits
IEC_SNODEV	= $80		; device not present
IEC_SEOI	= $40		; last byte received
IEC_STOUT	= $02		; timeout
IEC_SBRK	= $01		; CTRL-C while waiting without a limit

; port A bits
IEC_OATN	= $10
IEC_OCLK	= $20
IEC_ODATA	= $40
IEC_OALL	= IEC_OATN+IEC_OCLK+IEC_ODATA

; port B bits
IEC_ICLK	= $20
IEC_IDATA	= $40		; tested as V after BIT

IEC_MODE	= $8B		; 8255A: mode 0, A = output, B = C = input

; long timeout, a unit is 0.9s at 1MHz. The drive may be spinning up or retrying
IEC_LONG	= 30


;---------------------------------------------------------------------------
; Layer 1 - bus lines
;---------------------------------------------------------------------------

; set up the 8255A and release the bus

IEC_INIT
	LDA	#IEC_MODE
	STA	CONF_8255		; this also clears port A, so all lines get released
	LDA	#$00
	STA	IEC_ST
	LDX	#IEC_LONG
	STX	IEC_LIMIT
	TAX				; set Z
	BEQ	IEC_PUT			; branch always

; release all three lines

IEC_FREE
	LDA	IEC_PASH
	AND	#$FF-IEC_OALL
	JMP	IEC_PUT

IEC_CLKLO
	LDA	IEC_PASH
	ORA	#IEC_OCLK
	BNE	IEC_PUT			; branch always

IEC_CLKHI
	LDA	IEC_PASH
	AND	#$FF-IEC_OCLK
	JMP	IEC_PUT

IEC_DATALO
	LDA	IEC_PASH
	ORA	#IEC_ODATA
	BNE	IEC_PUT			; branch always

IEC_DATAHI
	LDA	IEC_PASH
	AND	#$FF-IEC_ODATA
IEC_PUT
	STA	IEC_PASH
	STA	PA_8255
	RTS

; short delays, use X

IEC_D60
	LDX	#22			; 60us at 2MHz
	!8	$2C			; skip next LDX
IEC_D20
	LDX	#6			; 20us at 2MHz
IEC_DX
	DEX
	BNE	IEC_DX
	RTS

; 1ms at 2MHz

IEC_D1MS
	LDY	#17
-	JSR	IEC_D60
	DEY
	BNE	-
	RTS

; load the timeout counter. Bytes in progress get about 60ms at 1MHz

IEC_TSHORT
	LDA	#$F0
	STA	IEC_T1
	LDA	#1
	BNE	IEC_TSET		; branch always
IEC_TLONG
	LDA	#0
	STA	IEC_T1
	LDA	IEC_LIMIT
IEC_TSET
	STA	IEC_T2
	LDA	#0
	STA	IEC_T0
	RTS

; count one step of the timeout, Z = 1 when it expires

IEC_TICK
	INC	IEC_T0
	BNE	IEC_TICKX
	LDA	IEC_T2
	BEQ	IEC_TICKN		; no time limit
	INC	IEC_T1
	BNE	IEC_TICKX
	DEC	IEC_T2
IEC_TICKX
	RTS
IEC_TICKN
	INC	IEC_T1
	LDA	IEC_T1
	AND	#$1F
	BNE	IEC_TICKX
	JSR	IEC_BRK			; look at the keyboard a few times a second
	LDA	#1			; C not changed
	BCC	IEC_TICKX
	ORA	IEC_ST			; b0 = IEC_SBRK
	STA	IEC_ST
	LDA	#0			; "expired"
	RTS

; wait for a line level, C = 1 if the timeout expires first. These loops must react
; quickly: once the listener is ready the talker has less than 200us to go on

IEC_WDATAHI
	BIT	PB_8255
	BVS	IEC_WOK
	JSR	IEC_TICK
	BNE	IEC_WDATAHI
IEC_WFAIL
	SEC
	RTS

IEC_WDATALO
	BIT	PB_8255
	BVC	IEC_WOK
	JSR	IEC_TICK
	BNE	IEC_WDATALO
	BEQ	IEC_WFAIL		; branch always

IEC_WCLKHI
	LDA	PB_8255
	AND	#IEC_ICLK
	BNE	IEC_WOK
	JSR	IEC_TICK
	BNE	IEC_WCLKHI
	BEQ	IEC_WFAIL		; branch always

IEC_WCLKLO
	LDA	PB_8255
	AND	#IEC_ICLK
	BEQ	IEC_WOK
	JSR	IEC_TICK
	BNE	IEC_WCLKLO
	BEQ	IEC_WFAIL		; branch always

IEC_WOK
	CLC
	RTS


;---------------------------------------------------------------------------
; Layer 2 - byte transfer
;---------------------------------------------------------------------------

; send A to the listener. We are the talker, so CLK is held low between bytes.
; IEC_LAST b7 marks the last byte, it is cleared afterwards.
; C = 1 on error, reason in IEC_ST. Uses A,X,Y

IEC_SEND
	STA	IEC_BYTE
	PHP
	SEI				; timing matters from here
	JSR	IEC_TX
	LDA	#0
	STA	IEC_LAST
	BCS	IEC_XERR
IEC_XOK
	PLP
	CLC
	RTS
IEC_XERR
	PLP
	SEC
	RTS

IEC_TX
	JSR	IEC_DATAHI
	JSR	IEC_D20			; let the line settle
	BIT	PB_8255
	BVS	IEC_ENODEV		; nobody holds DATA, so nobody listens

	JSR	IEC_TLONG		; the drive may be busy writing to disk
	JSR	IEC_CLKHI		; ready to send
	BIT	IEC_LAST
	BPL	IEC_TX1			; not the last byte

	JSR	IEC_WDATAHI		; listener ready. Keep quiet now, it will
	BCS	IEC_ETOUT		; notice and acknowledge EOI with a DATA pulse
	JSR	IEC_TSHORT
	JSR	IEC_WDATALO
	BCS	IEC_ETOUT
	JSR	IEC_TSHORT
IEC_TX1
	JSR	IEC_WDATAHI		; listener ready for data
	BCS	IEC_ETOUT
	JSR	IEC_CLKLO

	LDA	#8
	STA	IEC_BITS
IEC_TX2
	LSR	IEC_BYTE		; LSB first
	BCS	+			; 1 = DATA released, it already is
	JSR	IEC_DATALO
+	JSR	IEC_D20			; data set up
	JSR	IEC_D20
	JSR	IEC_CLKHI		; data valid
	JSR	IEC_D20
	JSR	IEC_D20
	LDA	IEC_PASH		; CLK low and DATA released in one go
	AND	#$FF-IEC_ODATA
	ORA	#IEC_OCLK
	JSR	IEC_PUT
	DEC	IEC_BITS
	BNE	IEC_TX2

	JSR	IEC_TSHORT
	JSR	IEC_WDATALO		; listener accepts the byte
	BCS	IEC_ETOUT
	JMP	IEC_D60			; gap between bytes, C is still 0

IEC_ENODEV
	LDA	#IEC_SNODEV
	!8	$2C			; skip next LDA
IEC_ETOUT
	LDA	#IEC_STOUT
	ORA	IEC_ST
	STA	IEC_ST
	SEC
	RTS

; receive a byte into A. We are the listener, so DATA is held low between bytes.
; IEC_SEOI in IEC_ST is set with the last byte.
; C = 1 on error, reason in IEC_ST. Uses A,X,Y

IEC_RECV
	PHP
	SEI
	JSR	IEC_RX
	BCS	IEC_XERR
	PLP
	LDA	IEC_BYTE
	CLC
	RTS

IEC_RX
	JSR	IEC_TLONG		; the drive may be looking for the file
	JSR	IEC_CLKHI
	JSR	IEC_WCLKHI		; talker ready to send
	BCS	IEC_ETOUT

	LDA	#0
	STA	IEC_BITS		; no EOI seen
IEC_RX1
	JSR	IEC_DATAHI		; ready for data
	LDY	#40			; talker answers in 200us, or it is EOI
-	LDA	PB_8255
	AND	#IEC_ICLK
	BEQ	IEC_RX2			; CLK low, bits are coming
	DEY
	BNE	-

	LDA	IEC_BITS
	BNE	IEC_ETOUT		; quiet again after EOI, there is no data
	INC	IEC_BITS
	LDA	IEC_ST
	ORA	#IEC_SEOI
	STA	IEC_ST
	JSR	IEC_DATALO		; acknowledge EOI
	JSR	IEC_D60
	JMP	IEC_RX1

; the clock pulse can be as short as 20us, so these two loops take only 15 cycles.
; they give up after about 1s at 1MHz

IEC_RX2
	LDA	#8
	STA	IEC_BITS
	LDY	#0
	STY	IEC_T1
IEC_RX3
	LDA	PB_8255			; CLK and DATA from the same read
	ASL
	ASL				; C = DATA, N = CLK
	BMI	IEC_RX4
	DEY
	BNE	IEC_RX3
	INC	IEC_T1
	BNE	IEC_RX3
	JMP	IEC_ETOUT
IEC_RX4
	ROR	IEC_BYTE		; LSB first
-	LDA	PB_8255
	AND	#IEC_ICLK
	BEQ	+
	DEY
	BNE	-
	INC	IEC_T1
	BNE	-
	JMP	IEC_ETOUT
+	DEC	IEC_BITS
	BNE	IEC_RX3

	JSR	IEC_DATALO		; byte accepted
	JSR	IEC_D60
	BIT	IEC_ST
	BVC	IEC_RX5
	JSR	IEC_DATAHI		; that was the last byte, let the bus go
IEC_RX5
	CLC
	RTS


;---------------------------------------------------------------------------
; Layer 3 - bus commands. All return C = 1 on error
;---------------------------------------------------------------------------

; send command byte A with ATN low, ATN and CLK stay low

IEC_ATN
	PHA
	LDA	#0
	STA	IEC_LAST
	LDA	IEC_PASH
	AND	#$FF-IEC_ODATA
	ORA	#IEC_OATN+IEC_OCLK
	JSR	IEC_PUT
	JSR	IEC_D1MS		; every device pulls DATA low in 1ms
	PLA
	JMP	IEC_SEND

; tell IEC_DEV to listen on channel A ($60, $E0 or $F0 + channel)

IEC_LISTEN
	PHA
	LDA	IEC_DEV
	ORA	#$20
	JSR	IEC_ATN
	PLA				; C not changed
	BCS	IEC_RET
	JSR	IEC_ATN
	BCS	IEC_RET
	LDA	IEC_PASH
	AND	#$FF-IEC_OATN
	JSR	IEC_PUT
	JSR	IEC_D60
	CLC
IEC_RET
	RTS

; tell IEC_DEV to talk on channel A ($60 + channel) and change places with it

IEC_TALK
	PHA
	LDA	#0
	STA	IEC_ST			; clear old EOI
	LDA	IEC_DEV
	ORA	#$40
	JSR	IEC_ATN
	PLA				; C not changed
	BCS	IEC_RET
	JSR	IEC_ATN
	BCS	IEC_RET
	JSR	IEC_DATALO		; we listen now
	LDA	IEC_PASH
	AND	#$FF-IEC_OATN-IEC_OCLK
	JSR	IEC_PUT
	LDA	#0			; the drive takes over CLK at once. If it doesn't
	STA	IEC_T1			; in 0.9s (at 1MHz) it is not there, the commands
	LDA	#1			; were accepted by some other device
	JSR	IEC_TSET
	JSR	IEC_WCLKLO
	BCC	IEC_RET
	JMP	IEC_ENODEV

IEC_UNTALK
	LDA	#$5F
	!8	$2C			; skip next LDA
IEC_UNLISTEN
	LDA	#$3F
	JSR	IEC_ATN
	PHP
	LDA	IEC_PASH
	AND	#$FF-IEC_OATN
	JSR	IEC_PUT
	JSR	IEC_D60
	JSR	IEC_FREE
	JSR	IEC_D60
	PLP
	RTS

; send drive command IEC_NAME

IEC_CMD
	LDA	#$6F			; channel 15
	BNE	IEC_OPEN0		; branch always

; open file IEC_NAME on channel IEC_SA

IEC_OPEN
	LDA	IEC_SA
	ORA	#$F0
IEC_OPEN0
	LDX	#0
	STX	IEC_ST
	JSR	IEC_LISTEN
	BCS	IEC_OPENE
	LDX	#0
IEC_OPEN1
	STX	IEC_IDX
	LDA	IEC_NAME,X
	INX
	CPX	IEC_NLEN
	BNE	+
	DEC	IEC_LAST		; last character, 0 -> $FF
+	JSR	IEC_SEND
	BCS	IEC_OPENE
	LDX	IEC_IDX
	INX
	CPX	IEC_NLEN
	BNE	IEC_OPEN1
	JMP	IEC_UNLISTEN
IEC_OPENE
	JSR	IEC_FREE
	SEC
	RTS

; close channel IEC_SA

IEC_CLOSE
	LDA	IEC_SA
	ORA	#$E0
	JSR	IEC_LISTEN
	BCS	IEC_OPENE
	JMP	IEC_UNLISTEN

; read the drive status, like "62, FILE NOT FOUND,00,00", into IEC_SBUF.
; C = 1 if it can't be read, otherwise Z = 1 if the drive reports no error

IEC_STATUS
	LDA	#0
	STA	IEC_IDX
	STA	IEC_SBUF
	LDA	#$6F			; channel 15
	JSR	IEC_TALK
	BCS	IEC_OPENE
IEC_STAT1
	JSR	IEC_RECV
	BCS	IEC_OPENE
	CMP	#$0D
	BEQ	IEC_STAT2
	LDX	IEC_IDX
	CPX	#IEC_SMAX
	BCS	IEC_STAT2
	STA	IEC_SBUF,X
	INX
	STX	IEC_IDX
	LDA	#0
	STA	IEC_SBUF,X
	BIT	IEC_ST
	BVC	IEC_STAT1
IEC_STAT2
	JSR	IEC_UNTALK
	BCS	IEC_OPENE
	LDA	IEC_SBUF		; codes below 20 are not errors
	CMP	#'2'
	BCS	+
	LDA	#0
+	CLC
	ORA	#0			; set Z
	RTS
