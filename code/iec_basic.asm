; LOAD, SAVE and DISK for EhBASIC over the IEC bus
;
;	LOAD "name"[,device]	load a program, device is 8 if not given
;	SAVE "name"[,device]	save the program
;	LOAD "$"[,device]	print the directory, program in memory is kept
;	DISK			print the drive status
;	DISK "command"[,device]	send a command to the drive and print the status
;
; Some commands: "N:NAME,ID" format, "S:NAME" delete, "R:NEW=OLD" rename, "V" validate,
; "I" initialise, SD2IEC only: "CD:DIR", "CD_" one level up, "MD:DIR", "RD:DIR"
;
; Names are sent in upper case, as Commodore drives expect. A program is stored as a
; PRG file: load address and then tokenised lines, exactly as they are in memory. The
; address is ignored by LOAD and the line links are rebuilt, so files still load if
; Ram_base changes. C64 programs use different tokens and will not run.

; get file name and device number from the command

IEC_ARGS
	JSR	IEC_ARGS0
	LDA	IEC_NLEN
	BEQ	IEC_AFC			; empty name
	RTS

; the same, but the string can be empty

IEC_ARGS0
	LDA	#IEC_LONG		; normal timeout
	STA	IEC_LIMIT
	JSR	LAB_EVEX		; evaluate expression
	JSR	LAB_EVST		; must be a string, A = length, ut1_pl = pointer
	CMP	#IEC_NMAX+1
	BCS	IEC_ALS
	STA	IEC_NLEN
	TAY
	BEQ	IEC_ARGS3
IEC_ARGS1
	DEY
	LDA	(ut1_pl),Y
	CMP	#'a'
	BCC	+
	CMP	#'z'+1
	BCS	+
	AND	#$DF			; to upper case
+	STA	IEC_NAME,Y
	TYA
	BNE	IEC_ARGS1

IEC_ARGS3
	LDX	#8			; default device
	JSR	LAB_GBYT
	BEQ	IEC_ARGS2
	JSR	LAB_1C01		; scan for ","
	JSR	LAB_GTBY		; get byte in X
	BNE	IEC_ASN			; something follows
	CPX	#4
	BCC	IEC_AFC
	CPX	#31
	BCS	IEC_AFC
IEC_ARGS2
	STX	IEC_DEV
	RTS

IEC_AFC
	JMP	LAB_FCER		; function call error
IEC_ASN
	JMP	LAB_SNER		; syntax error
IEC_ALS
	LDX	#$1A			; string too long error
	JMP	LAB_XERR

; open the file and ask the drive if it is happy with that

IEC_FOPEN
	JSR	IEC_OPEN
	BCS	IEC_FAIL
	JSR	IEC_STATUS
	BCS	IEC_FAIL
	BNE	IEC_DISKERR
	RTS

; bus error: explain it and go back to BASIC

IEC_FAIL
	JSR	IEC_FREE
	LDX	#$24			; device not present error
	BIT	IEC_ST
	BMI	+
	LDX	#$26			; disk error
+	JMP	LAB_XERR

; drive reported an error, IEC_SBUF has the message

IEC_DISKERR
	JSR	IEC_CLOSE
IEC_DISKMSG
	JSR	IEC_MSG
	LDX	#$26			; disk error
	JMP	LAB_XERR

; print drive status from IEC_SBUF

IEC_MSG
	JSR	LAB_CRLF
	LDY	#0
-	LDA	IEC_SBUF,Y
	BEQ	+
	JSR	LAB_PRNA
	INY
	BNE	-
+	RTS

; C = 1 if CTRL-C was pressed. The bus just waits meanwhile

IEC_BRK
	JSR	V_INPT
	BCC	+
	CMP	#$03
	BEQ	+			; equal sets C
	CLC
+	RTS

; print "Break" and go back to BASIC

IEC_BREAK
	JSR	LAB_1491		; flush stack
	LDA	#<LAB_BMSG
	LDY	#>LAB_BMSG
	JMP	LAB_1269

; IEC_PTR = start of program

IEC_START
	LDA	Smeml
	STA	IEC_PTR
	LDA	Smemh
	STA	IEC_PTR+1
	RTS


; DISK token found, go do it the way LAB_1609 does with other commands

IEC_DISKV
	LDA	#>(IEC_DISK-1)
	PHA
	LDA	#<(IEC_DISK-1)
	PHA
	JMP	LAB_IGBY		; increment and scan memory, then "return" to IEC_DISK

; perform DISK

IEC_DISK
	BNE	IEC_DISK1		; branch if something follows
	LDA	#8			; status of the default device
	STA	IEC_DEV
	LDA	#IEC_LONG
	STA	IEC_LIMIT
	LDA	#0
	STA	IEC_NLEN
	BEQ	IEC_DISK2		; branch always
IEC_DISK1
	JSR	IEC_ARGS0
	LDA	IEC_NLEN
	BEQ	IEC_DISK2		; nothing to send
	JSR	IEC_CMD
	BCS	IEC_DISKF
	LDA	#0			; formatting takes over a minute, so wait
	STA	IEC_LIMIT		; for the status as long as it needs
IEC_DISK2
	JSR	IEC_STATUS
	BCS	IEC_DISKF
	BEQ	IEC_DISK3		; no error
	LDA	IEC_NLEN
	BEQ	IEC_DISK3		; only asked for the status
	LDA	IEC_SBUF
	CMP	#'7'			; 73 is the message after drive reset
	BNE	IEC_DISKMSG
	LDA	IEC_SBUF+1
	CMP	#'3'
	BNE	IEC_DISKMSG
IEC_DISK3
	JSR	IEC_MSG
	JMP	LAB_CRLF
IEC_DISKF
	LDA	IEC_ST
	LSR				; C = IEC_SBRK
	BCS	+
	JMP	IEC_FAIL
+	JMP	IEC_BREAK		; the drive goes on on its own


; perform SAVE

IEC_SAVE
	JSR	IEC_ARGS
	LDA	#1			; channel 1 creates a PRG file
	STA	IEC_SA
	JSR	IEC_FOPEN
	LDA	#$61
	JSR	IEC_LISTEN
	BCS	IEC_SAVEE
	JSR	IEC_START
	LDA	IEC_PTR			; load address first
	JSR	IEC_SEND
	BCS	IEC_SAVEE
	LDA	IEC_PTR+1
	JSR	IEC_SEND
	BCS	IEC_SAVEE

IEC_SAVE1
	LDY	#0
	LDA	(IEC_PTR),Y
	INC	IEC_PTR
	BNE	+
	INC	IEC_PTR+1
+	LDX	IEC_PTR			; Svarl is the first byte after the program
	CPX	Svarl
	BNE	+
	LDX	IEC_PTR+1
	CPX	Svarh
	BNE	+
	DEC	IEC_LAST		; last byte, 0 -> $FF
+	JSR	IEC_SEND
	BCS	IEC_SAVEE
	LDA	IEC_PTR+1
	CMP	Svarh
	BNE	+
	LDA	IEC_PTR
	CMP	Svarl
	BEQ	IEC_SAVE2		; all sent
+	LDA	IEC_PTR
	AND	#$3F
	BNE	IEC_SAVE1
	JSR	IEC_BRK			; check for CTRL-C every 64 bytes
	BCC	IEC_SAVE1

	JSR	IEC_UNLISTEN
	JSR	IEC_CLOSE
	JMP	IEC_BREAK

IEC_SAVE2
	JSR	IEC_UNLISTEN
	BCS	IEC_SAVEF
	JSR	IEC_CLOSE
	BCS	IEC_SAVEF
	JSR	IEC_STATUS		; disk full and write errors show up here
	BCS	IEC_SAVEF
	BNE	IEC_SAVED
	RTS
IEC_SAVEF
	JMP	IEC_FAIL
IEC_SAVED
	JMP	IEC_DISKMSG

; transfer broke, the drive may know why

IEC_SAVEE
	LDA	IEC_ST
	STA	IEC_ERR
	JSR	IEC_UNLISTEN
	JMP	IEC_WHY


; perform LOAD

IEC_LOAD
	JSR	IEC_ARGS
	LDA	#0			; channel 0 reads a PRG file
	STA	IEC_SA
	JSR	IEC_FOPEN
	LDA	#$60
	JSR	IEC_TALK
	BCC	+
	JMP	IEC_LOADE
+	LDA	IEC_NAME
	CMP	#'$'
	BNE	+
	JMP	IEC_DIR

+	JSR	IEC_RECV		; skip load address
	BCS	IEC_LOADE
	JSR	IEC_RECV
	BCS	IEC_LOADE
	BIT	IEC_ST
	BVS	IEC_LOADF		; nothing more in the file

	JSR	IEC_START		; from here on the old program is lost
IEC_LOAD1
	JSR	IEC_RECV
	BCS	IEC_LOADN
	LDX	IEC_PTR
	CPX	Ememl
	LDX	IEC_PTR+1
	TAY				; keep the byte, C not changed
	TXA
	SBC	Ememh
	BCS	IEC_LOADO		; end of memory
	TYA
	LDY	#0
	STA	(IEC_PTR),Y
	INC	IEC_PTR
	BNE	+
	INC	IEC_PTR+1
+	BIT	IEC_ST
	BVS	IEC_LOAD2		; that was the last byte
	LDA	IEC_PTR
	AND	#$3F
	BNE	IEC_LOAD1
	JSR	IEC_BRK			; check for CTRL-C every 64 bytes
	BCC	IEC_LOAD1

	JSR	IEC_LEND
	JSR	LAB_1463		; NEW
	JMP	IEC_BREAK

IEC_LOAD2
	JSR	IEC_UNTALK
	JSR	IEC_STATUS		; a read error also ends the file
	BCS	IEC_LOADN
	BNE	IEC_LOADD
	JSR	IEC_CLOSE
	JSR	IEC_LINK		; rebuild line links
	BCS	IEC_LOADB
	JSR	LAB_1477		; clear variables and flush stack
	JMP	LAB_1274		; warm start

; LOAD failed with the old program already overwritten

IEC_LOADD
	JSR	LAB_1463		; NEW
	JMP	IEC_DISKERR
IEC_LOADB
	JSR	LAB_1463		; NEW
	LDX	#$28			; file format error
	JMP	LAB_XERR
IEC_LOADO
	JSR	IEC_LEND
	JSR	LAB_1463		; NEW
	JMP	LAB_OMER		; out of memory error
IEC_LOADN
	JSR	LAB_1463		; NEW
	JMP	IEC_LOADE

; LOAD failed, the old program is still there

IEC_LOADF
	JSR	IEC_LEND
	LDX	#$28			; file format error
	JMP	LAB_XERR
IEC_LOADE
	LDA	IEC_ST
	STA	IEC_ERR
	JSR	IEC_UNTALK

; print drive's reason for the failure, or if it has none, use IEC_ERR

IEC_WHY
	JSR	IEC_STATUS
	BCS	+
	BEQ	+
	JMP	IEC_DISKERR
+	JSR	IEC_CLOSE
	LDA	IEC_ERR
	STA	IEC_ST
	JMP	IEC_FAIL

IEC_LEND
	JSR	IEC_UNTALK
	JMP	IEC_CLOSE


; rebuild line links of a program loaded to Smeml, IEC_PTR points after its last byte.
; sets Svarl. C = 1 if this doesn't look like a program

IEC_LINK
	LDA	IEC_PTR			; Svarl = end of data - 2, the last place
	SEC				; where the end marker can be
	SBC	#2
	STA	Svarl
	LDA	IEC_PTR+1
	SBC	#0
	STA	Svarh
	JSR	IEC_START
IEC_LINK1
	LDA	Svarl			; line start must not be after that
	CMP	IEC_PTR
	LDA	Svarh
	SBC	IEC_PTR+1
	BCC	IEC_LINKE
	LDY	#1
	LDA	(IEC_PTR),Y		; link high byte
	BEQ	IEC_LINK3		; end of program
	LDY	#3			; skip link and line number
-	INY
	BEQ	IEC_LINKE		; line too long
	LDA	(IEC_PTR),Y
	BNE	-
	TYA				; next line = this + Y + 1
	SEC
	ADC	IEC_PTR
	TAX
	LDA	IEC_PTR+1
	ADC	#0
	LDY	#1
	STA	(IEC_PTR),Y
	PHA
	TXA
	DEY
	STA	(IEC_PTR),Y
	STA	IEC_PTR
	PLA
	STA	IEC_PTR+1
	BNE	IEC_LINK1		; branch always
IEC_LINK3
	LDA	IEC_PTR			; variables start after the end marker
	CLC
	ADC	#2
	STA	Svarl
	LDA	IEC_PTR+1
	ADC	#0
	STA	Svarh
	CLC
	RTS
IEC_LINKE
	SEC
	RTS


; print the directory. It comes as a BASIC program: size is the line number

IEC_DIR
	JSR	IEC_RECV		; skip load address
	BCS	IEC_DIRE
	JSR	IEC_RECV
	BCS	IEC_DIRE
IEC_DIR1
	JSR	IEC_RECV		; link, 0 = end
	BCS	IEC_DIRE
	STA	IEC_PTR
	JSR	IEC_RECV
	BCS	IEC_DIRE
	ORA	IEC_PTR
	BEQ	IEC_DIR9
	BIT	IEC_ST
	BVS	IEC_DIR9
	JSR	IEC_RECV		; size
	BCS	IEC_DIRE
	STA	IEC_PTR
	JSR	IEC_RECV
	BCS	IEC_DIRE
	PHA
	JSR	LAB_CRLF
	PLA
	LDX	IEC_PTR
	JSR	LAB_295E		; print XA as unsigned integer
	JSR	LAB_18E0		; print " "
IEC_DIR2
	JSR	IEC_RECV
	BCS	IEC_DIRE
	TAX
	BEQ	IEC_DIR3		; end of line
	JSR	IEC_ASCII
	BCS	+			; not printable
	JSR	LAB_PRNA
+	BIT	IEC_ST
	BVC	IEC_DIR2
	BVS	IEC_DIR9		; branch always
IEC_DIR3
	BIT	IEC_ST
	BVS	IEC_DIR9
	JSR	IEC_BRK			; CTRL-C ends the listing
	BCC	IEC_DIR1
IEC_DIR9
	JSR	IEC_LEND
	JMP	LAB_CRLF
IEC_DIRE
	JMP	IEC_LOADE

; convert PETSCII character A to ASCII, C = 1 if there is nothing to print

IEC_ASCII
	CMP	#$A0			; shifted space
	BEQ	IEC_ASCSP
	CMP	#$C1			; shifted letters
	BCC	+
	CMP	#$DB
	BCS	+
	AND	#$7F
+	CMP	#' '
	BCC	IEC_ASCNO		; control codes
	CMP	#$80
	BCC	IEC_ASCOK
	CMP	#$A0
	BCC	IEC_ASCNO		; more control codes
	LDA	#'?'			; graphics
	!8	$2C			; skip next LDA
IEC_ASCSP
	LDA	#' '
IEC_ASCOK
	CLC
	RTS
IEC_ASCNO
	SEC
	RTS
