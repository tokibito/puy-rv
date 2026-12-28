unit Rv.Machine;

// A computer with one RV32IMA hart (machine and user mode, no MMU), RAM and a few devices.
//
// Written from the RISC-V specifications (Unprivileged ISA; Privileged Architecture; PLIC;
// ACLINT), the data sheet of the 16550 UART, and what the Linux kernel asks of them.
//
// The words of the RAM are the lower halves of the elements of FRam. The upper halves hold what
// the decoder found for a word that has run as an instruction; a store replaces the whole
// element, so it can never leave an old decoding behind (DECISIONS.md D-02).

{$R-}
{$Q-}

interface

uses
  System.Diagnostics,
  System.SysUtils;

const
  // The addresses of the machine, as signed 32-bit numbers
  RamBase = Int64(-2147483648); // $80000000
  UartBase = $10000000;
  PlicBase = $0C000000;
  ClintBase = $11000000;
  SysconBase = $11100000;

  UartIrq = 1;
  TimebaseFrequency = 1000000;

type
  TMachineState = (Running, PoweredOff, Rebooting, Failed);

  TMachine = class(TRefObject)
  private
    FRam: TArray<Int64>;
    FRamSize: Integer;
    FX: TArray<Integer>;
    // The index in FRam of the next instruction
    FPC: Integer;
    FInstRet: Int64;
    FReservation: Integer;
    // Machine mode; else user mode
    FMachineMode: Boolean;
    FWaiting: Boolean;
    FState: TMachineState;
    FFailure: string;

    // CSRs
    FMStatus: Integer;
    FMie: Integer;
    FMip: Integer;
    FMTVec: Integer;
    FMScratch: Integer;
    FMEpc: Integer;
    FMCause: Integer;
    FMTVal: Integer;
    FMCounterEn: Integer;

    // CLINT
    FMTimeCmp: Int64;
    // mtime = the clock (FCountTime: the instructions div FCountTime) + FTimeBase
    FTimeBase: Int64;
    FCountTime: Int64;
    FClock: TStopwatch;

    // UART
    FRx: TArray<Byte>;
    FRxHead: Integer;
    FRxTail: Integer;
    FTx: TArray<Byte>;
    FTxCount: Integer;
    FIer: Integer;
    FLcr: Integer;
    FMcr: Integer;
    FFcr: Integer;
    FScr: Integer;
    FDivisor: Integer;
    FThrePending: Boolean;

    // PLIC (one source, one context)
    FPlicPriority: Integer;
    FPlicEnable: Integer;
    FPlicThreshold: Integer;
    FPlicClaimed: Boolean;

    function Decode(W, At: Integer): Int64;
    procedure RunSlice(Count: Int64);
    function Rare(W: Int64; At: Integer): Integer;
    function Trap(Cause, Value, At: Integer): Integer;
    function StopAt(Index: Integer): Integer;
    function JumpTo(Address: Int64; At: Integer): Integer;
    function ReadCsr(Number: Integer; out Value: Integer): Boolean;
    function WriteCsr(Number, Value: Integer): Boolean;
    function InterruptReady: Boolean;
    procedure UpdateInterrupts;
    function LoadStore(W: Int64; Address: Integer): Boolean;
    function Misaligned(W: Int64; Address: Integer): Boolean;
    function SlowAccess(W: Int64; Address, At: Integer): Integer;
    function Load(Address, Size: Integer; out Value: Integer): Boolean;
    function Store(Address, Size, Value: Integer): Boolean;
    function DeviceRead(Address, Size: Integer; out Value: Integer): Boolean;
    function DeviceWrite(Address, Size, Value: Integer): Boolean;
    function UartRead(Reg: Integer): Integer;
    procedure UartWrite(Reg, Value: Integer);
    function UartInterrupt: Boolean;
    function GetTime: Int64;
    function GetRegister(Index: Integer): Integer;
    procedure SetRegister(Index, Value: Integer);
    function GetPC: Integer;
    procedure SetPC(Value: Integer);
  public
    // RamSize: a power of 2, from 1 MiB to 1 GiB
    constructor Create(ARamSize: Integer);

    // Runs about Count instructions; fewer when the hart waits for an interrupt (Waiting) or the
    // machine stops (State)
    procedure Run(Count: Int64);

    // Makes mtime follow the number of instructions, so that every run is the same
    procedure UseInstructionClock(InstructionsPerMicrosecond: Integer);
    // Whether mtime follows the number of instructions
    function HasInstructionClock: Boolean;
    // The microseconds until the timer interrupt (0: it is due)
    function MicrosecondsToTimer: Int64;
    // Moves the instruction clock on while the hart waits
    procedure SkipTime(Microseconds: Int64);

    // What the guest will read from the UART
    procedure Receive(const Bytes: TBytes; Count: Integer);
    function PendingInput: Integer;
    // Takes what the guest wrote to the UART
    function TakeOutput: TBytes;

    // Copies bytes into the RAM / out of it; the address is that of the guest
    procedure WriteRam(Address: Int64; const Bytes: TBytes; Offset, Count: Integer);
    function ReadRam(Address: Int64; Count: Integer): TBytes;
    function ReadWord(Address: Int64): Integer;

    // The words of the RAM, for the snapshots
    function RamIndexIsZero(First, Count: Integer): Boolean;
    function GetWords(First, Count: Integer): TArray<Integer>;
    procedure SetWordAt(Index, Value: Integer);
    // The rest of the state as numbers, for the snapshots
    function SaveState: TArray<Int64>;
    procedure RestoreState(const S: TArray<Int64>);

    property Registers[Index: Integer]: Integer read GetRegister write SetRegister;
    property PC: Integer read GetPC write SetPC;
    property RamSize: Integer read FRamSize;
    property InstructionCount: Int64 read FInstRet;
    property State: TMachineState read FState;
    property Failure: string read FFailure;
    property Waiting: Boolean read FWaiting;
    property Time: Int64 read GetTime;
  end;

{$IFDEF COUNT_OPS}
var
  CountPairs: TArray<Int64>;
  LastOp: Int64;
{$ENDIF}

implementation

uses
  Puy.Bytes;

const
  // Written by tools/genloop.pas from Loop.tmpl and Loop.weights: do not edit
  // <generated numbers>
  opUNDECODED = 0;
  opADD = 1;
  opSRAI = 2;
  opAMO = 3;
  opNOP = 4;
  opBLT = 5;
  opLUI = 6;
  opSLTIU = 7;
  opXORI = 8;
  opBNE = 9;
  opADDS = 10;
  opADDI = 11;
  opSWSP = 12;
  opBEQZ = 13;
  opLBU = 14;
  opLWSP = 15;
  opLI = 16;
  opSB = 17;
  opLHU = 18;
  opSLTI = 19;
  opORI = 20;
  opDIV = 21;
  opLX0 = 22;
  opMULHSU = 23;
  opMULH = 24;
  opREM = 25;
  opSRA = 26;
  opREMU = 27;
  opSLT = 28;
  opMULHU = 29;
  opSRL = 30;
  opLB = 31;
  opOR = 32;
  opANDI = 33;
  opSUB = 34;
  opSYSTEM = 35;
  opMUL = 36;
  opJALR = 37;
  opJR = 38;
  opSLLI = 39;
  opADDIS = 40;
  opSW = 41;
  opAUIPC = 42;
  opSRLI = 43;
  opJAL = 44;
  opBGE = 45;
  opAND = 46;
  opMV = 47;
  opXOR = 48;
  opBEQ = 49;
  opSLL = 50;
  opLR = 51;
  opSC = 52;
  opSH = 53;
  opDIVU = 54;
  opLH = 55;
  opSLTU = 56;
  opJ = 57;
  opBLTU = 58;
  opBGEU = 59;
  opBNEZ = 60;
  opLW = 61;
  atUNDECODED = Int64(0) shl 56;
  atADD = Int64(1) shl 56;
  atSRAI = Int64(2) shl 56;
  atAMO = Int64(3) shl 56;
  atNOP = Int64(4) shl 56;
  atBLT = Int64(5) shl 56;
  atLUI = Int64(6) shl 56;
  atSLTIU = Int64(7) shl 56;
  atXORI = Int64(8) shl 56;
  atBNE = Int64(9) shl 56;
  atADDS = Int64(10) shl 56;
  atADDI = Int64(11) shl 56;
  atSWSP = Int64(12) shl 56;
  atBEQZ = Int64(13) shl 56;
  atLBU = Int64(14) shl 56;
  atLWSP = Int64(15) shl 56;
  atLI = Int64(16) shl 56;
  atSB = Int64(17) shl 56;
  atLHU = Int64(18) shl 56;
  atSLTI = Int64(19) shl 56;
  atORI = Int64(20) shl 56;
  atDIV = Int64(21) shl 56;
  atLX0 = Int64(22) shl 56;
  atMULHSU = Int64(23) shl 56;
  atMULH = Int64(24) shl 56;
  atREM = Int64(25) shl 56;
  atSRA = Int64(26) shl 56;
  atREMU = Int64(27) shl 56;
  atSLT = Int64(28) shl 56;
  atMULHU = Int64(29) shl 56;
  atSRL = Int64(30) shl 56;
  atLB = Int64(31) shl 56;
  atOR = Int64(32) shl 56;
  atANDI = Int64(33) shl 56;
  atSUB = Int64(34) shl 56;
  atSYSTEM = Int64(35) shl 56;
  atMUL = Int64(36) shl 56;
  atJALR = Int64(37) shl 56;
  atJR = Int64(38) shl 56;
  atSLLI = Int64(39) shl 56;
  atADDIS = Int64(40) shl 56;
  atSW = Int64(41) shl 56;
  atAUIPC = Int64(42) shl 56;
  atSRLI = Int64(43) shl 56;
  atJAL = Int64(44) shl 56;
  atBGE = Int64(45) shl 56;
  atAND = Int64(46) shl 56;
  atMV = Int64(47) shl 56;
  atXOR = Int64(48) shl 56;
  atBEQ = Int64(49) shl 56;
  atSLL = Int64(50) shl 56;
  atLR = Int64(51) shl 56;
  atSC = Int64(52) shl 56;
  atSH = Int64(53) shl 56;
  atDIVU = Int64(54) shl 56;
  atLH = Int64(55) shl 56;
  atSLTU = Int64(56) shl 56;
  atJ = Int64(57) shl 56;
  atBLTU = Int64(58) shl 56;
  atBGEU = Int64(59) shl 56;
  atBNEZ = Int64(60) shl 56;
  atLW = Int64(61) shl 56;
  // </generated numbers>

  // mstatus
  StatusMIE = $8;
  StatusMPIE = $80;
  StatusMPP = $1800;
  // mie and mip
  IrqTimer = $80;
  IrqExternal = $800;
  IrqSoftware = $8;

  CauseFetchMisaligned = 0;
  CauseFetchFault = 1;
  CauseIllegal = 2;
  CauseBreakpoint = 3;
  CauseLoadMisaligned = 4;
  CauseLoadFault = 5;
  CauseStoreMisaligned = 6;
  CauseStoreFault = 7;
  CauseUserCall = 8;
  CauseMachineCall = 11;

  RxSize = 65536;
  NoAccess = Int64(1) shl 40;
  // The numbers of the operations are in the upper 8 bits of a word
  OneOp = Int64(1) shl 56;

var
  // The ticks of TStopwatch in a microsecond
  ClockTicks: Int64;

{ TMachine }

constructor TMachine.Create(ARamSize: Integer);
begin
  inherited Create;
  if (ARamSize < 1 shl 20) or (ARamSize > 1 shl 30) or (ARamSize and (ARamSize - 1) <> 0) then
    raise EArgumentException.Create('the size of the RAM must be a power of 2 from 1 MiB to 1 GiB');
  FRamSize := ARamSize;
  // One word more, which is never written: running off the end stops at it
  SetLength(FRam, ARamSize div 4 + 1);
  SetLength(FX, 32);
  SetLength(FRx, RxSize);
  SetLength(FTx, 256);
  FMachineMode := True;
  FReservation := 1;
  FMTimeCmp := High(Int64);
  FClock := TStopwatch.StartNew;
end;

function TMachine.Decode(W, At: Integer): Int64;
var
  Op, Imm: Integer;
begin
  var Rd := (W shr 7) and 31;
  var Rs1 := (W shr 15) and 31;
  var Rs2 := (W shr 20) and 31;
  var F3 := (W shr 12) and 7;
  var F7 := (W shr 25) and 127;
  // The I immediate
  var ImmI := W.ShiftRightArithmetic(20);
  Op := opSYSTEM; // illegal unless found below
  Imm := 0;
  if At >= FRamSize div 4 then
    Exit(Int64(opSYSTEM) shl 56);
  case W and 127 of
    $37:
      Op := opLUI;
    $17:
      Op := opAUIPC;
    $6F:
    begin
      var Offset := (W.ShiftRightArithmetic(11) and Integer(-1048576)) or (W and $FF000) or
          ((W shr 9) and $800) or ((W shr 20) and $7FE);
      var Target := Int64(At) + Offset div 4;
      Imm := Offset div 4 - 1;
      if (Offset and 3 = 0) and (Imm >= -32768) and (Imm <= 32767) and (Target >= 0) and
          (Target < FRamSize div 4) then
      begin
        if Rd = 0 then
          Op := opJ
        else
          Op := opJAL;
      end;
    end;
    $67:
      if F3 = 0 then
      begin
        Imm := ImmI;
        if Rd = 0 then
          Op := opJR
        else
          Op := opJALR;
      end;
    $63:
    begin
      var Offset := (W.ShiftRightArithmetic(19) and Integer(-4096)) or ((W shl 4) and $800) or
          ((W shr 20) and $7E0) or ((W shr 7) and $1E);
      var Target := At + Offset div 4;
      Imm := Offset div 4 - 1;
      if (Offset and 3 = 0) and (Target >= 0) and (Target < FRamSize div 4) then
        case F3 of
          0:
            if Rs2 = 0 then Op := opBEQZ else Op := opBEQ;
          1:
            if Rs2 = 0 then Op := opBNEZ else Op := opBNE;
          4:
            Op := opBLT;
          5:
            Op := opBGE;
          6:
            Op := opBLTU;
          7:
            Op := opBGEU;
        end;
    end;
    $03:
    begin
      Imm := ImmI;
      case F3 of
        0:
          Op := opLB;
        1:
          Op := opLH;
        2:
          Op := opLW;
        4:
          Op := opLBU;
        5:
          Op := opLHU;
      end;
      if (Rd = 0) and (Op <> opSYSTEM) then
        Op := opLX0
      else if (Op = opLW) and (Rs1 = 2) then
        Op := opLWSP;
    end;
    $23:
    begin
      Imm := (ImmI and -32) or Rd;
      case F3 of
        0:
          Op := opSB;
        1:
          Op := opSH;
        2:
          if Rs1 = 2 then
            Op := opSWSP
          else
            Op := opSW;
      end;
    end;
    $13:
    begin
      Imm := ImmI;
      case F3 of
        0:
          if Rs1 = 0 then
            Op := opLI
          else if Imm = 0 then
            Op := opMV
          else if Rs1 = Rd then
            Op := opADDIS
          else
            Op := opADDI;
        1:
          if F7 = 0 then
            Op := opSLLI;
        2:
          Op := opSLTI;
        3:
          Op := opSLTIU;
        4:
          Op := opXORI;
        5:
          if F7 = 0 then
            Op := opSRLI
          else if F7 = 32 then
            Op := opSRAI;
        6:
          Op := opORI;
        7:
          Op := opANDI;
      end;
      if (Rd = 0) and (Op <> opSYSTEM) then
        Op := opNOP;
    end;
    $33:
    begin
      case F7 of
        0:
          case F3 of
            0:
              if Rs1 = Rd then
                Op := opADDS
              else
                Op := opADD;
            1:
              Op := opSLL;
            2:
              Op := opSLT;
            3:
              Op := opSLTU;
            4:
              Op := opXOR;
            5:
              Op := opSRL;
            6:
              Op := opOR;
            7:
              Op := opAND;
          end;
        32:
          case F3 of
            0:
              Op := opSUB;
            5:
              Op := opSRA;
          end;
        1:
          case F3 of
            0:
              Op := opMUL;
            1:
              Op := opMULH;
            2:
              Op := opMULHSU;
            3:
              Op := opMULHU;
            4:
              Op := opDIV;
            5:
              Op := opDIVU;
            6:
              Op := opREM;
            7:
              Op := opREMU;
          end;
      end;
      if (Rd = 0) and (Op <> opSYSTEM) then
        Op := opNOP;
    end;
    $0F:
      if F3 <= 1 then
        Op := opNOP;
    $2F:
      if F3 = 2 then
      begin
        Imm := (W shr 27) and 31;
        case Imm of
          2:
            if Rs2 = 0 then
              Op := opLR;
          3:
            Op := opSC;
          0, 1, 4, 8, 12, 16, 20, 24, 28:
            Op := opAMO;
        end;
      end;
  end;
  if (Rd = 0) and ((Op = opLUI) or (Op = opAUIPC)) then
    Op := opNOP;
  Result := (Int64(Op) shl 56) or (Int64(Imm and $FFFF) shl 40) or (Int64(W) and $FFFFFFFF);
end;

procedure TMachine.RunSlice(Count: Int64);
const
  AuipcBias = RamBase - 4;
var
  W: Int64;
begin
  // Locals only in the loop: a register of the VM for each. The arrays are references to the
  // ones of the machine
  var M := FRam;
  var X := FX;
  var PC := FPC;
  var K := FInstRet - PC;
  var Limit := FInstRet + Count;
  var OffMask := FRamSize - 1;
  // An address is in the RAM and aligned if these bits of it are those of RamBase
  var MaskB := Int64(-1) - OffMask;
  var MaskH := MaskB or 1;
  var MaskW := MaskB or 3;
  // The target of jalr: its lowest bit is ignored
  var MaskJ := MaskB or 2;
  var Slow := NoAccess;
  {$IFDEF COUNT_OPS}
  if CountPairs = nil then
    SetLength(CountPairs, 128 * 128);
  {$ENDIF}
  W := M[PC];
  while True do
  begin
    // Written by tools/genloop.pas from Loop.tmpl and Loop.weights: do not edit
    // <generated loop>
    PC := PC + 1;
    if W < atSW then
    begin
      if W >= atLWSP then
      begin
        if W >= atANDI then
        begin
          if W >= atADDIS then
          begin
            // ADDIS
            // rd = rs1
            var R := (W shr 7) and 31;
            X[R] := X[R] + SmallInt(W shr 40);
            W := M[PC];
            Continue;
          end;
          if W >= atJR then
          begin
            if W >= atSLLI then
            begin
              // SLLI
              X[(W shr 7) and 31] := X[(W shr 15) and 31] shl ((W shr 20) and 31);
              W := M[PC];
              Continue;
            end;
            // JR
            var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
            if A and MaskJ = RamBase then
            begin
              var N := (A and OffMask) shr 2;
              K := K + PC - N;
              PC := N;
              if K + PC > Limit then Break;
              W := M[PC];
              Continue;
            end;
            Slow := A;
            Break;
          end;
          if W >= atSUB then
          begin
            if W >= atSYSTEM then
            begin
              if W >= atMUL then
              begin
                if W >= atJALR then
                begin
                  // JALR
                  var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
                  if A and MaskJ = RamBase then
                  begin
                    X[(W shr 7) and 31] := Integer((Int64(PC) shl 2) + RamBase);
                    var N := (A and OffMask) shr 2;
                    K := K + PC - N;
                    PC := N;
                    if K + PC > Limit then Break;
                    W := M[PC];
                    Continue;
                  end;
                  Slow := A;
                  Break;
                end;
                // MUL
                X[(W shr 7) and 31] := X[(W shr 15) and 31] * X[(W shr 20) and 31];
                W := M[PC];
                Continue;
              end;
              // SYSTEM
              // CSR instructions, ecall, ebreak, mret, wfi and everything illegal or rare, by the method Rare
              FInstRet := K + PC;
              var N := Rare(W, PC - 1);
              if N < 0 then
              begin
                PC := -1 - N;
                K := FInstRet - PC;
                Break;
              end;
              K := K + PC - N;
              PC := N;
              if K + PC > Limit then Break;
              W := M[PC];
              Continue;
            end;
            // SUB
            X[(W shr 7) and 31] := X[(W shr 15) and 31] - X[(W shr 20) and 31];
            W := M[PC];
            Continue;
          end;
          // ANDI
          X[(W shr 7) and 31] := X[(W shr 15) and 31] and SmallInt(W shr 40);
          W := M[PC];
          Continue;
        end;
        if W < atLI then
        begin
          // LWSP
          while True do
          begin
            var A := X[2] + SmallInt(W shr 40);
            if A and MaskW = RamBase then
              X[(W shr 7) and 31] := Integer(M[(A and OffMask) shr 2])
            else if not Misaligned(W, A) then
            begin
              Slow := A;
              Break;
            end;
            W := M[PC];
            if W < atLWSP then Break;
            if W >= atLWSP + OneOp then Break;
            PC := PC + 1;
          end;
          if Slow <> NoAccess then
            Break;
          W := M[PC];
          Continue;
        end;
        if W < atSB then
        begin
          // LI
          X[(W shr 7) and 31] := SmallInt(W shr 40);
          W := M[PC];
          Continue;
        end;
        if W < atLHU then
        begin
          // SB
          var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
          if A and MaskB = RamBase then
          begin
            var I := (A and OffMask) shr 2;
            var S := (A and 3) shl 3;
            M[I] := (Integer(M[I]) and not (255 shl S)) or ((X[(W shr 20) and 31] and 255) shl S);
            W := M[PC];
            Continue;
          end;
          Slow := A;
          Break;
        end;
        if W >= atOR then
        begin
          // OR
          X[(W shr 7) and 31] := X[(W shr 15) and 31] or X[(W shr 20) and 31];
          W := M[PC];
          Continue;
        end;
        if W >= atSRL then
        begin
          if W >= atLB then
          begin
            // LB
            var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
            if A and MaskB = RamBase then
            begin
              X[(W shr 7) and 31] := ShortInt(M[(A and OffMask) shr 2] shr ((A and 3) shl 3));
              W := M[PC];
              Continue;
            end;
            Slow := A;
            Break;
          end;
          // SRL
          X[(W shr 7) and 31] := X[(W shr 15) and 31] shr (X[(W shr 20) and 31] and 31);
          W := M[PC];
          Continue;
        end;
        if W < atSLTI then
        begin
          // LHU
          var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
          if A and MaskH = RamBase then
          begin
            X[(W shr 7) and 31] := (M[(A and OffMask) shr 2] shr ((A and 3) shl 3)) and 65535;
            W := M[PC];
            Continue;
          end;
          if Misaligned(W, A) then
          begin
            W := M[PC];
            Continue;
          end;
          Slow := A;
          Break;
        end;
        if W < atDIV then
        begin
          if W >= atORI then
          begin
            // ORI
            X[(W shr 7) and 31] := X[(W shr 15) and 31] or SmallInt(W shr 40);
            W := M[PC];
            Continue;
          end;
          // SLTI
          if X[(W shr 15) and 31] < SmallInt(W shr 40) then X[(W shr 7) and 31] := 1
          else X[(W shr 7) and 31] := 0;
          W := M[PC];
          Continue;
        end;
        if W >= atMULHU then
        begin
          // MULHU
          X[(W shr 7) and 31] := Integer(
            ((Int64(X[(W shr 15) and 31]) and $FFFFFFFF) *
                (Int64(X[(W shr 20) and 31]) and $FFFFFFFF)) shr 32
          );
          W := M[PC];
          Continue;
        end;
        if W < atLX0 then
        begin
          // DIV
          var D := X[(W shr 20) and 31];
          if D <> 0 then X[(W shr 7) and 31] := Integer(Int64(X[(W shr 15) and 31]) div D)
          else X[(W shr 7) and 31] := -1;
          W := M[PC];
          Continue;
        end;
        if W >= atSLT then
        begin
          // SLT
          if X[(W shr 15) and 31] < X[(W shr 20) and 31] then X[(W shr 7) and 31] := 1
          else X[(W shr 7) and 31] := 0;
          W := M[PC];
          Continue;
        end;
        if W >= atREMU then
        begin
          // REMU
          var D := Int64(X[(W shr 20) and 31]) and $FFFFFFFF;
          var N := X[(W shr 15) and 31];
          if D <> 0 then X[(W shr 7) and 31] := Integer((Int64(N) and $FFFFFFFF) mod D)
          else X[(W shr 7) and 31] := N;
          W := M[PC];
          Continue;
        end;
        if W >= atSRA then
        begin
          // SRA
          X[(W shr 7) and 31] := Integer(
            Int64(X[(W shr 15) and 31]) shr (X[(W shr 20) and 31] and 31)
          );
          W := M[PC];
          Continue;
        end;
        if W >= atREM then
        begin
          // REM
          var D := X[(W shr 20) and 31];
          var N := X[(W shr 15) and 31];
          if D <> 0 then X[(W shr 7) and 31] := Integer(Int64(N) mod D)
          else X[(W shr 7) and 31] := N;
          W := M[PC];
          Continue;
        end;
        if W >= atMULH then
        begin
          // MULH
          X[(W shr 7) and 31] := Integer(
            (Int64(X[(W shr 15) and 31]) * Int64(X[(W shr 20) and 31])) shr 32
          );
          W := M[PC];
          Continue;
        end;
        if W < atMULHSU then
        begin
          // LX0
          // A load to x0: only its access matters
          Slow := X[(W shr 15) and 31] + SmallInt(W shr 40);
          Break;
        end;
        // MULHSU
        X[(W shr 7) and 31] := Integer(
          (Int64(X[(W shr 15) and 31]) * (Int64(X[(W shr 20) and 31]) and $FFFFFFFF)) shr 32
        );
        W := M[PC];
        Continue;
      end;
      if W >= atSWSP then
      begin
        if W >= atBEQZ then
        begin
          if W >= atLBU then
          begin
            // LBU
            var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
            if A and MaskB = RamBase then
            begin
              X[(W shr 7) and 31] := (M[(A and OffMask) shr 2] shr ((A and 3) shl 3)) and 255;
              W := M[PC];
              Continue;
            end;
            Slow := A;
            Break;
          end;
          // BEQZ
          if X[(W shr 15) and 31] = 0 then
          begin
            var O := SmallInt(W shr 40);
            PC := PC + O;
            K := K - O;
            if K + PC > Limit then Break;
          end;
          W := M[PC];
          Continue;
        end;
        // SWSP
        while True do
        begin
          var A := X[2] + SmallInt(W shr 40);
          if A and MaskW = RamBase then
            M[(A and OffMask) shr 2] := X[(W shr 20) and 31]
          else if not Misaligned(W, A) then
          begin
            Slow := A;
            Break;
          end;
          W := M[PC];
          if W < atSWSP then Break;
          if W >= atSWSP + OneOp then Break;
          PC := PC + 1;
        end;
        if Slow <> NoAccess then
          Break;
        W := M[PC];
        Continue;
      end;
      if W >= atADDS then
      begin
        if W >= atADDI then
        begin
          // ADDI
          X[(W shr 7) and 31] := X[(W shr 15) and 31] + SmallInt(W shr 40);
          W := M[PC];
          Continue;
        end;
        // ADDS
        var R := (W shr 7) and 31;
        X[R] := X[R] + X[(W shr 20) and 31];
        W := M[PC];
        Continue;
      end;
      if W < atSRAI then
      begin
        if W >= atADD then
        begin
          // ADD
          X[(W shr 7) and 31] := X[(W shr 15) and 31] + X[(W shr 20) and 31];
          W := M[PC];
          Continue;
        end;
        // UNDECODED
        PC := PC - 1;
        M[PC] := Decode(Integer(W), PC);
        W := M[PC];
        Continue;
      end;
      if W >= atBNE then
      begin
        // BNE
        if X[(W shr 15) and 31] <> X[(W shr 20) and 31] then
        begin
          var O := SmallInt(W shr 40);
          PC := PC + O;
          K := K - O;
          if K + PC > Limit then Break;
        end;
        W := M[PC];
        Continue;
      end;
      if W >= atLUI then
      begin
        if W >= atSLTIU then
        begin
          if W >= atXORI then
          begin
            // XORI
            X[(W shr 7) and 31] := X[(W shr 15) and 31] xor SmallInt(W shr 40);
            W := M[PC];
            Continue;
          end;
          // SLTIU
          if UInt64(X[(W shr 15) and 31]) < UInt64(SmallInt(W shr 40)) then X[(W shr 7) and 31] := 1
          else X[(W shr 7) and 31] := 0;
          W := M[PC];
          Continue;
        end;
        // LUI
        X[(W shr 7) and 31] := Integer(W and -4096);
        W := M[PC];
        Continue;
      end;
      if W >= atBLT then
      begin
        // BLT
        if X[(W shr 15) and 31] < X[(W shr 20) and 31] then
        begin
          var O := SmallInt(W shr 40);
          PC := PC + O;
          K := K - O;
          if K + PC > Limit then Break;
        end;
        W := M[PC];
        Continue;
      end;
      if W < atAMO then
      begin
        // SRAI
        X[(W shr 7) and 31] := Integer(Int64(X[(W shr 15) and 31]) shr ((W shr 20) and 31));
        W := M[PC];
        Continue;
      end;
      if W >= atNOP then
      begin
        // NOP
        // fence and fence.i too: a store always clears what the decoder added to a word
        W := M[PC];
        Continue;
      end;
      // AMO
      var A := X[(W shr 15) and 31];
      if A and MaskW = RamBase then
      begin
        var I := (A and OffMask) shr 2;
        var Old := Integer(M[I]);
        var V := X[(W shr 20) and 31];
        var F := SmallInt(W shr 40);
        if F = 0 then
          M[I] := Old + V
        else if F = 1 then
          M[I] := V
        else if F = 8 then
          M[I] := Old or V
        else if F = 12 then
          M[I] := Old and V
        else if F = 4 then
          M[I] := Old xor V
        else if F = 16 then
        begin
          if V < Old then M[I] := V else M[I] := Old;
        end
        else if F = 20 then
        begin
          if V > Old then M[I] := V else M[I] := Old;
        end
        else if F = 24 then
        begin
          if UInt64(V) < UInt64(Old) then M[I] := V else M[I] := Old;
        end
        else
        begin
          if UInt64(V) > UInt64(Old) then M[I] := V else M[I] := Old;
        end;
        X[(W shr 7) and 31] := Old;
        X[0] := 0;
        W := M[PC];
        Continue;
      end;
      Slow := A;
      Break;
    end;
    if W < atXOR then
    begin
      if W >= atAUIPC then
      begin
        if W >= atMV then
        begin
          // MV
          X[(W shr 7) and 31] := X[(W shr 15) and 31];
          W := M[PC];
          Continue;
        end;
        if W >= atJAL then
        begin
          if W >= atBGE then
          begin
            if W >= atAND then
            begin
              // AND
              X[(W shr 7) and 31] := X[(W shr 15) and 31] and X[(W shr 20) and 31];
              W := M[PC];
              Continue;
            end;
            // BGE
            if X[(W shr 15) and 31] >= X[(W shr 20) and 31] then
            begin
              var O := SmallInt(W shr 40);
              PC := PC + O;
              K := K - O;
              if K + PC > Limit then Break;
            end;
            W := M[PC];
            Continue;
          end;
          // JAL
          X[(W shr 7) and 31] := Integer((Int64(PC) shl 2) + RamBase);
          var O := SmallInt(W shr 40);
          PC := PC + O;
          K := K - O;
          if K + PC > Limit then Break;
          W := M[PC];
          Continue;
        end;
        if W >= atSRLI then
        begin
          // SRLI
          X[(W shr 7) and 31] := X[(W shr 15) and 31] shr ((W shr 20) and 31);
          W := M[PC];
          Continue;
        end;
        // AUIPC
        X[(W shr 7) and 31] := Integer((W and -4096) + (Int64(PC) shl 2) + AuipcBias);
        W := M[PC];
        Continue;
      end;
      // SW
      while True do
      begin
        var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
        if A and MaskW = RamBase then
          M[(A and OffMask) shr 2] := X[(W shr 20) and 31]
        else if not Misaligned(W, A) then
        begin
          Slow := A;
          Break;
        end;
        W := M[PC];
        if W < atSW then Break;
        if W >= atSW + OneOp then Break;
        PC := PC + 1;
      end;
      if Slow <> NoAccess then
        Break;
      W := M[PC];
      Continue;
    end;
    if W >= atLW then
    begin
      // LW
      while True do
      begin
        var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
        if A and MaskW = RamBase then
          X[(W shr 7) and 31] := Integer(M[(A and OffMask) shr 2])
        else if not Misaligned(W, A) then
        begin
          Slow := A;
          Break;
        end;
        W := M[PC];
        if W < atLW then Break;
        PC := PC + 1;
      end;
      if Slow <> NoAccess then
        Break;
      W := M[PC];
      Continue;
    end;
    if W >= atBLTU then
    begin
      if W >= atBNEZ then
      begin
        // BNEZ
        if X[(W shr 15) and 31] <> 0 then
        begin
          var O := SmallInt(W shr 40);
          PC := PC + O;
          K := K - O;
          if K + PC > Limit then Break;
        end;
        W := M[PC];
        Continue;
      end;
      if W >= atBGEU then
      begin
        // BGEU
        if UInt64(X[(W shr 15) and 31]) >= UInt64(X[(W shr 20) and 31]) then
        begin
          var O := SmallInt(W shr 40);
          PC := PC + O;
          K := K - O;
          if K + PC > Limit then Break;
        end;
        W := M[PC];
        Continue;
      end;
      // BLTU
      if UInt64(X[(W shr 15) and 31]) < UInt64(X[(W shr 20) and 31]) then
      begin
        var O := SmallInt(W shr 40);
        PC := PC + O;
        K := K - O;
        if K + PC > Limit then Break;
      end;
      W := M[PC];
      Continue;
    end;
    if W >= atJ then
    begin
      // J
      var O := SmallInt(W shr 40);
      PC := PC + O;
      K := K - O;
      if K + PC > Limit then Break;
      W := M[PC];
      Continue;
    end;
    if W < atBEQ then
    begin
      // XOR
      X[(W shr 7) and 31] := X[(W shr 15) and 31] xor X[(W shr 20) and 31];
      W := M[PC];
      Continue;
    end;
    if W < atSLL then
    begin
      // BEQ
      if X[(W shr 15) and 31] = X[(W shr 20) and 31] then
      begin
        var O := SmallInt(W shr 40);
        PC := PC + O;
        K := K - O;
        if K + PC > Limit then Break;
      end;
      W := M[PC];
      Continue;
    end;
    if W >= atSLTU then
    begin
      // SLTU
      if UInt64(X[(W shr 15) and 31]) < UInt64(X[(W shr 20) and 31]) then X[(W shr 7) and 31] := 1
      else X[(W shr 7) and 31] := 0;
      W := M[PC];
      Continue;
    end;
    if W < atLR then
    begin
      // SLL
      X[(W shr 7) and 31] := X[(W shr 15) and 31] shl (X[(W shr 20) and 31] and 31);
      W := M[PC];
      Continue;
    end;
    if W >= atSH then
    begin
      if W >= atDIVU then
      begin
        if W >= atLH then
        begin
          // LH
          var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
          if A and MaskH = RamBase then
          begin
            X[(W shr 7) and 31] := SmallInt(M[(A and OffMask) shr 2] shr ((A and 3) shl 3));
            W := M[PC];
            Continue;
          end;
          if Misaligned(W, A) then
          begin
            W := M[PC];
            Continue;
          end;
          Slow := A;
          Break;
        end;
        // DIVU
        var D := Int64(X[(W shr 20) and 31]) and $FFFFFFFF;
        if D <> 0 then X[(W shr 7) and 31] := Integer(
          (Int64(X[(W shr 15) and 31]) and $FFFFFFFF) div D
        )
        else X[(W shr 7) and 31] := -1;
        W := M[PC];
        Continue;
      end;
      // SH
      var A := X[(W shr 15) and 31] + SmallInt(W shr 40);
      if A and MaskH = RamBase then
      begin
        var I := (A and OffMask) shr 2;
        var S := (A and 3) shl 3;
        M[I] := (Integer(M[I]) and not (65535 shl S)) or ((X[(W shr 20) and 31] and 65535) shl S);
        W := M[PC];
        Continue;
      end;
      if Misaligned(W, A) then
      begin
        W := M[PC];
        Continue;
      end;
      Slow := A;
      Break;
    end;
    if W >= atSC then
    begin
      // SC
      var A := X[(W shr 15) and 31];
      if A and MaskW = RamBase then
      begin
        if FReservation = A then
        begin
          M[(A and OffMask) shr 2] := X[(W shr 20) and 31];
          X[(W shr 7) and 31] := 0;
        end
        else
          X[(W shr 7) and 31] := 1;
        X[0] := 0;
        // No aligned address is 1
        FReservation := 1;
        W := M[PC];
        Continue;
      end;
      Slow := A;
      Break;
    end;
    // LR
    var A := X[(W shr 15) and 31];
    if A and MaskW = RamBase then
    begin
      FReservation := A;
      X[(W shr 7) and 31] := Integer(M[(A and OffMask) shr 2]);
      X[0] := 0;
      W := M[PC];
      Continue;
    end;
    Slow := A;
    Break;
    // </generated loop>
  end;
  FPC := PC;
  FInstRet := K + PC;
  if Slow <> NoAccess then
  begin
    // The loop stopped at an instruction that needs a device, a misaligned address, or a trap
    FPC := SlowAccess(W, Integer(Slow), PC - 1);
    UpdateInterrupts;
  end;
end;

procedure TMachine.Run(Count: Int64);
begin
  var Last := FInstRet + Count;
  FWaiting := False;
  while (FInstRet < Last) and (FState = TMachineState.Running) do
  begin
    UpdateInterrupts;
    if InterruptReady then
    begin
      var Ready := FMip and FMie;
      if Ready and IrqExternal <> 0 then
        FPC := Trap(Integer(-2147483637), 0, FPC)
      else if Ready and IrqSoftware <> 0 then
        FPC := Trap(Integer(-2147483645), 0, FPC)
      else
        FPC := Trap(Integer(-2147483641), 0, FPC);
    end;
    RunSlice(Last - FInstRet);
    if FWaiting then
    begin
      UpdateInterrupts;
      // wfi ends when an interrupt is pending, even one mstatus.MIE holds back
      if FMip and FMie = 0 then
        Break;
      FWaiting := False;
    end;
  end;
end;

{ Traps, CSRs and the other rare instructions }

function TMachine.StopAt(Index: Integer): Integer;
begin
  Result := -1 - Index;
end;

// The index of the target of a jump, or that of the trap handler if it is not in the RAM
function TMachine.JumpTo(Address: Int64; At: Integer): Integer;
begin
  var A := Integer(Address);
  if A and 3 <> 0 then
    Exit(Trap(CauseFetchMisaligned, A, At));
  if A and (Int64(-1) - (FRamSize - 1)) <> RamBase then
  begin
    // The fault is at the target: that is where mepc must point
    Result := Trap(CauseFetchFault, A, At);
    FMEpc := A;
    Exit;
  end;
  Result := (A and (FRamSize - 1)) shr 2;
end;

// Enters the trap handler: the index of its first instruction
function TMachine.Trap(Cause, Value, At: Integer): Integer;
begin
  FMCause := Cause;
  FMTVal := Value;
  FMEpc := Integer(Int64(At) shl 2 + RamBase);
  FReservation := 1;
  var Status := FMStatus and not (StatusMPIE or StatusMPP or StatusMIE);
  if FMStatus and StatusMIE <> 0 then
    Status := Status or StatusMPIE;
  if FMachineMode then
    Status := Status or StatusMPP;
  FMStatus := Status;
  FMachineMode := True;
  var Target := FMTVec and -4;
  if (FMTVec and 1 <> 0) and (Cause < 0) then
    Target := Target + (Cause and 63) shl 2;
  if Target and (Int64(-1) - (FRamSize - 1)) <> RamBase then
  begin
    FState := TMachineState.Failed;
    FFailure := Format(
      'trap %d at %.8x, and mtvec (%.8x) is not in the RAM',
      [Cause, FMEpc, FMTVec]
    );
    Exit(At);
  end;
  Result := (Target and (FRamSize - 1)) shr 2;
end;

function TMachine.InterruptReady: Boolean;
begin
  Result := (FMip and FMie <> 0) and (not FMachineMode or (FMStatus and StatusMIE <> 0));
end;

procedure TMachine.UpdateInterrupts;
begin
  var Ip := FMip and IrqSoftware;
  if GetTime >= FMTimeCmp then
    Ip := Ip or IrqTimer;
  if not FPlicClaimed and (FPlicEnable and (1 shl UartIrq) <> 0) and
      (FPlicPriority > FPlicThreshold) and UartInterrupt then
    Ip := Ip or IrqExternal;
  FMip := Ip;
end;

// Runs the instruction W at the index At, which the loop has no body for. The index of the next
// one, given to StopAt if the slice must end (FInstRet counts the instruction already).
function TMachine.Rare(W: Int64; At: Integer): Integer;
begin
  var I := Integer(W);
  var Rd := (I shr 7) and 31;
  var Rs1 := (I shr 15) and 31;
  var F3 := (I shr 12) and 7;
  if At >= FRamSize div 4 then
  begin
    Result := Trap(CauseFetchFault, Integer(Int64(At) shl 2 + RamBase), At);
    if FState <> TMachineState.Running then
      Result := StopAt(Result);
    Exit;
  end;
  Result := -1;
  case I and 127 of
    $6F:
    begin
      // jal further than the loop goes, or to a wrong address
      var Offset := (I.ShiftRightArithmetic(11) and Integer(-1048576)) or (I and $FF000) or
          ((I shr 9) and $800) or ((I shr 20) and $7FE);
      Result := JumpTo(Int64(At) shl 2 + RamBase + Offset, At);
      if (Rd <> 0) and (Offset and 3 = 0) then
        FX[Rd] := Integer(Int64(At + 1) shl 2 + RamBase);
    end;
    $63:
      if (F3 <> 2) and (F3 <> 3) then
      begin
        // A branch to a wrong address: an exception only if it is taken
        var Offset := (I.ShiftRightArithmetic(19) and Integer(-4096)) or ((I shl 4) and $800) or
            ((I shr 20) and $7E0) or ((I shr 7) and $1E);
        var A := FX[Rs1];
        var B := FX[(I shr 20) and 31];
        var Taken := False;
        case F3 shr 1 of
          0:
            Taken := A = B;
          2:
            Taken := A < B;
          3:
            Taken := UInt64(A) < UInt64(B);
        end;
        if F3 and 1 <> 0 then
          Taken := not Taken;
        if Taken then
          Result := JumpTo(Int64(At) shl 2 + RamBase + Offset, At)
        else
          Result := At + 1;
      end;
    $73:
      if F3 = 0 then
      begin
        if I = $73 then
        begin
          if FMachineMode then
            Result := Trap(CauseMachineCall, 0, At)
          else
            Result := Trap(CauseUserCall, 0, At);
        end
        else if I = $100073 then
          Result := Trap(CauseBreakpoint, Integer(Int64(At) shl 2 + RamBase), At)
        else if (I = $30200073) and FMachineMode then
        begin
          // mret
          FMachineMode := FMStatus and StatusMPP <> 0;
          var Status := FMStatus and not (StatusMIE or StatusMPP);
          if FMStatus and StatusMPIE <> 0 then
            Status := Status or StatusMIE;
          FMStatus := Status or StatusMPIE;
          Result := JumpTo(FMEpc, At);
          if InterruptReady then
            Result := StopAt(Result);
        end
        else if I = $10500073 then
        begin
          // wfi
          FWaiting := True;
          Exit(StopAt(At + 1));
        end;
      end
      else if F3 <> 4 then
      begin
        var Number := (I shr 20) and $FFF;
        var Source := Rs1;
        if F3 < 4 then
          Source := FX[Rs1];
        // csrrs and csrrc with x0 or 0 do not write; csrrw with x0 does not read
        var Writes := (F3 and 3 = 1) or (Rs1 <> 0);
        var Old: Integer;
        var Allowed := (FMachineMode or (Number and $300 = 0)) and
            (not Writes or (Number and $C00 <> $C00)) and ReadCsr(Number, Old);
        if Allowed and Writes then
        begin
          var Value := Source;
          case F3 and 3 of
            2:
              Value := Old or Source;
            3:
              Value := Old and not Source;
          end;
          Allowed := WriteCsr(Number, Value);
        end;
        if Allowed then
        begin
          if Rd <> 0 then
            FX[Rd] := Old;
          Result := At + 1;
          if Writes and InterruptReady then
            Result := StopAt(Result);
          Exit;
        end;
      end;
  end;
  if Result = -1 then
    Result := Trap(CauseIllegal, I, At);
  if FState <> TMachineState.Running then
    Result := StopAt(At);
end;

function TMachine.ReadCsr(Number: Integer; out Value: Integer): Boolean;
begin
  Result := True;
  Value := 0;
  case Number of
    $300:
      Value := FMStatus;
    $301:
      Value := $40101101; // RV32 with I, M, A and user mode
    $304:
      Value := FMie;
    $305:
      Value := FMTVec;
    $306:
      Value := FMCounterEn;
    $340:
      Value := FMScratch;
    $341:
      Value := FMEpc;
    $342:
      Value := FMCause;
    $343:
      Value := FMTVal;
    $344:
    begin
      UpdateInterrupts;
      Value := FMip;
    end;
    $B00, $B02, $C00, $C02:
      Value := Integer(FInstRet);
    $B80, $B82, $C80, $C82:
      Value := Integer(FInstRet shr 32);
    $C01:
      Value := Integer(GetTime);
    $C81:
      Value := Integer(GetTime shr 32);
    // mstatush, mcountinhibit, mhpmevent, pmpcfg, pmpaddr, mhpmcounter, mvendorid, marchid,
    // mimpid, mhartid, mconfigptr: always 0
    $310, $320, $323..$33F, $3A0..$3EF, $B03..$B1F, $B83..$B9F, $F11..$F15:
      Value := 0;
  else
    Result := False;
  end;
  // User mode reads the counters mcounteren allows
  if not FMachineMode and (Number and $F60 = $C00) and
      ((FMCounterEn shr (Number and 31)) and 1 = 0) then
    Result := False;
end;

function TMachine.WriteCsr(Number, Value: Integer): Boolean;
begin
  Result := True;
  case Number of
    $300:
    begin
      FMStatus := Value and (StatusMIE or StatusMPIE or StatusMPP);
      // MPP holds machine or user mode only
      if FMStatus and StatusMPP <> StatusMPP then
        FMStatus := FMStatus and not StatusMPP;
    end;
    $304:
      FMie := Value and (IrqSoftware or IrqTimer or IrqExternal);
    $305:
      FMTVec := Value and not 2;
    $306:
      FMCounterEn := Value and 7;
    $340:
      FMScratch := Value;
    $341:
      FMEpc := Value and -4;
    $342:
      FMCause := Value;
    $343:
      FMTVal := Value;
  end;
  // The other ones ReadCsr knows keep their values
end;

{ Memory }

// Runs the load or store W; False: nothing answers at the address
function TMachine.LoadStore(W: Int64; Address: Integer): Boolean;
begin
  var I := Integer(W);
  var F3 := (I shr 12) and 7;
  var Size := 1 shl (F3 and 3);
  if I and 127 = $23 then
    Exit(Store(Address, Size, FX[(I shr 20) and 31]));
  var Value: Integer;
  Result := Load(Address, Size, Value);
  if not Result then
    Exit;
  case F3 of
    0:
      Value := ShortInt(Value);
    1:
      Value := SmallInt(Value);
  end;
  FX[(I shr 7) and 31] := Value;
  FX[0] := 0;
end;

// Runs the load or store W if its address is a misaligned one in the RAM
function TMachine.Misaligned(W: Int64; Address: Integer): Boolean;
begin
  Result := (Address < RamBase + FRamSize - 4) and LoadStore(W, Address);
end;

// Runs the load, store, atomic operation or jalr W at the index At, whose address is not an
// aligned one in the RAM: the index of the next instruction
function TMachine.SlowAccess(W: Int64; Address, At: Integer): Integer;
begin
  var I := Integer(W);
  Result := At + 1;
  case I and 127 of
    $03:
      if not LoadStore(W, Address) then
        Exit(Trap(CauseLoadFault, Address, At));
    $23:
      if not LoadStore(W, Address) then
        Exit(Trap(CauseStoreFault, Address, At));
    $67:
    begin
      Result := JumpTo(Address and -2, At);
      var Rd := (I shr 7) and 31;
      if (Rd <> 0) and (Address and 2 = 0) then
        FX[Rd] := Integer(Int64(At + 1) shl 2 + RamBase);
    end;
  else
    // Atomic operations work on aligned words of the RAM only
    var IsLoad := (I shr 27) and 31 = 2;
    if Address and 3 <> 0 then
    begin
      if IsLoad then
        Result := Trap(CauseLoadMisaligned, Address, At)
      else
        Result := Trap(CauseStoreMisaligned, Address, At);
    end
    else if IsLoad then
      Result := Trap(CauseLoadFault, Address, At)
    else
      Result := Trap(CauseStoreFault, Address, At);
  end;
end;

function TMachine.Load(Address, Size: Integer; out Value: Integer): Boolean;
begin
  Value := 0;
  var Offset := Int64(Address) - RamBase;
  if (Offset >= 0) and (Offset + Size <= FRamSize) then
  begin
    for var N := Size - 1 downto 0 do
    begin
      var At := Integer(Offset) + N;
      Value := (Value shl 8) or Integer((FRam[At shr 2] shr ((At and 3) shl 3)) and 255);
    end;
    Exit(True);
  end;
  Result := (Address and (Size - 1) = 0) and DeviceRead(Address, Size, Value);
end;

function TMachine.Store(Address, Size, Value: Integer): Boolean;
begin
  var Offset := Int64(Address) - RamBase;
  if (Offset >= 0) and (Offset + Size <= FRamSize) then
  begin
    for var N := 0 to Size - 1 do
    begin
      var At := Integer(Offset) + N;
      var Shift := (At and 3) shl 3;
      FRam[At shr 2] := (Integer(FRam[At shr 2]) and not (255 shl Shift)) or
          (((Value shr (N shl 3)) and 255) shl Shift);
    end;
    Exit(True);
  end;
  Result := (Address and (Size - 1) = 0) and DeviceWrite(Address, Size, Value);
end;

{ Devices }

function TMachine.GetTime: Int64;
begin
  if FCountTime > 0 then
    Result := FTimeBase + FInstRet div FCountTime
  else
    Result := FTimeBase + FClock.ElapsedTicks div ClockTicks;
end;

procedure TMachine.UseInstructionClock(InstructionsPerMicrosecond: Integer);
begin
  FCountTime := InstructionsPerMicrosecond;
end;

function TMachine.HasInstructionClock: Boolean;
begin
  Result := FCountTime > 0;
end;

function TMachine.MicrosecondsToTimer: Int64;
begin
  if FMie and IrqTimer = 0 then
    Exit(High(Int64));
  Result := FMTimeCmp - GetTime;
  if Result < 0 then
    Result := 0;
end;

procedure TMachine.SkipTime(Microseconds: Int64);
begin
  FTimeBase := FTimeBase + Microseconds;
end;

function TMachine.DeviceRead(Address, Size: Integer; out Value: Integer): Boolean;
begin
  Result := True;
  Value := 0;
  if (Address >= UartBase) and (Address < UartBase + 8) and (Size = 1) then
    Value := UartRead(Address - UartBase)
  else if (Address >= ClintBase) and (Address < ClintBase + $10000) then
  begin
    case (Address - ClintBase) and -4 of
      0:
        Value := (FMip shr 3) and 1;
      $4000:
        Value := Integer(FMTimeCmp);
      $4004:
        Value := Integer(FMTimeCmp shr 32);
      $BFF8:
        Value := Integer(GetTime);
      $BFFC:
        Value := Integer(GetTime shr 32);
    end;
    Value := Value.ShiftRightArithmetic((Address and 3) shl 3);
  end
  else if (Address >= PlicBase) and (Address < PlicBase + $400000) and (Size = 4) then
  begin
    case Address - PlicBase of
      4 * UartIrq:
        Value := FPlicPriority;
      $1000:
        if UartInterrupt then
          Value := 1 shl UartIrq;
      $2000:
        Value := FPlicEnable;
      $200000:
        Value := FPlicThreshold;
      $200004:
        // Claims the interrupt
        if not FPlicClaimed and UartInterrupt and (FPlicEnable and (1 shl UartIrq) <> 0) and
            (FPlicPriority > 0) then
        begin
          FPlicClaimed := True;
          Value := UartIrq;
        end;
    end;
  end
  else if (Address < SysconBase) or (Address >= SysconBase + $1000) then
    Result := False;
end;

function TMachine.DeviceWrite(Address, Size, Value: Integer): Boolean;
begin
  Result := True;
  if (Address >= UartBase) and (Address < UartBase + 8) and (Size = 1) then
    UartWrite(Address - UartBase, Value and 255)
  else if (Address >= ClintBase) and (Address < ClintBase + $10000) and (Size = 4) then
    case Address - ClintBase of
      0:
        FMip := (FMip and not IrqSoftware) or ((Value and 1) shl 3);
      $4000:
        FMTimeCmp := (FMTimeCmp and (Int64(-1) shl 32)) or (Int64(Value) and $FFFFFFFF);
      $4004:
        FMTimeCmp := (FMTimeCmp and $FFFFFFFF) or (Int64(Value) shl 32);
    end
  else if (Address >= PlicBase) and (Address < PlicBase + $400000) and (Size = 4) then
    case Address - PlicBase of
      4 * UartIrq:
        FPlicPriority := Value and 7;
      $2000:
        FPlicEnable := Value and (1 shl UartIrq);
      $200000:
        FPlicThreshold := Value and 7;
      $200004:
        if Value = UartIrq then
          FPlicClaimed := False;
    end
  else if (Address and -4 = SysconBase) then
  begin
    // The values the device tree gives to syscon-poweroff and syscon-reboot (Rv.DeviceTree)
    if Value and $FFFF = $5555 then
      FState := TMachineState.PoweredOff
    else if Value and $FFFF = $7777 then
      FState := TMachineState.Rebooting;
  end
  else
    Result := False;
end;

function TMachine.UartInterrupt: Boolean;
begin
  Result := ((FIer and 1 <> 0) and (FRxHead <> FRxTail)) or ((FIer and 2 <> 0) and FThrePending);
end;

function TMachine.UartRead(Reg: Integer): Integer;
begin
  Result := 0;
  var Dlab := FLcr and $80 <> 0;
  case Reg of
    0:
      if Dlab then
        Result := FDivisor and 255
      else if FRxHead <> FRxTail then
      begin
        Result := FRx[FRxHead];
        FRxHead := (FRxHead + 1) mod RxSize;
      end;
    1:
      if Dlab then
        Result := FDivisor shr 8
      else
        Result := FIer;
    2:
    begin
      if (FIer and 1 <> 0) and (FRxHead <> FRxTail) then
        Result := 4
      else if (FIer and 2 <> 0) and FThrePending then
      begin
        Result := 2;
        FThrePending := False;
      end
      else
        Result := 1;
      if FFcr and 1 <> 0 then
        Result := Result or $C0;
    end;
    3:
      Result := FLcr;
    4:
      Result := FMcr;
    5:
    begin
      // The transmitter is always empty
      Result := $60;
      if FRxHead <> FRxTail then
        Result := Result or 1;
    end;
    6:
      if FMcr and $10 <> 0 then
        // Loopback: the outputs of the modem control come back as its inputs
        Result := ((FMcr and 1) shl 5) or ((FMcr and 2) shl 3) or ((FMcr and $C) shl 4)
      else
        Result := $B0; // carrier, data set ready, clear to send
    7:
      Result := FScr;
  end;
end;

procedure TMachine.UartWrite(Reg, Value: Integer);
begin
  var Dlab := FLcr and $80 <> 0;
  case Reg of
    0:
      if Dlab then
        FDivisor := (FDivisor and $FF00) or Value
      else
      begin
        if FTxCount = Length(FTx) then
          SetLength(FTx, FTxCount * 2);
        FTx[FTxCount] := Value;
        Inc(FTxCount);
        FThrePending := True;
      end;
    1:
      if Dlab then
        FDivisor := (FDivisor and 255) or (Value shl 8)
      else
      begin
        if (Value and 2 <> 0) and (FIer and 2 = 0) then
          FThrePending := True;
        FIer := Value and 15;
      end;
    2:
    begin
      FFcr := Value;
      if Value and 2 <> 0 then
        FRxHead := FRxTail;
    end;
    3:
      FLcr := Value;
    4:
      FMcr := Value and 31;
    7:
      FScr := Value;
  end;
end;

procedure TMachine.Receive(const Bytes: TBytes; Count: Integer);
begin
  for var I := 0 to Count - 1 do
  begin
    var Next := (FRxTail + 1) mod RxSize;
    if Next = FRxHead then
      Exit; // full: lost, as with a real line
    FRx[FRxTail] := Bytes[I];
    FRxTail := Next;
  end;
end;

function TMachine.PendingInput: Integer;
begin
  Result := (FRxTail - FRxHead + RxSize) mod RxSize;
end;

function TMachine.TakeOutput: TBytes;
begin
  if FTxCount = 0 then
    Exit(nil);
  Result := Copy(FTx, 0, FTxCount);
  FTxCount := 0;
end;

{ Access from outside }

function TMachine.GetRegister(Index: Integer): Integer;
begin
  Result := FX[Index];
end;

procedure TMachine.SetRegister(Index, Value: Integer);
begin
  if Index <> 0 then
    FX[Index] := Value;
end;

function TMachine.GetPC: Integer;
begin
  Result := Integer(Int64(FPC) shl 2 + RamBase);
end;

procedure TMachine.SetPC(Value: Integer);
begin
  var Offset := Int64(Value) - RamBase;
  if (Offset < 0) or (Offset >= FRamSize) or (Offset and 3 <> 0) then
    raise EArgumentException.Create('the address is not that of an instruction in the RAM');
  FPC := Integer(Offset shr 2);
end;

procedure TMachine.WriteRam(Address: Int64; const Bytes: TBytes; Offset, Count: Integer);
begin
  var At := Integer(Integer(Address) - RamBase);
  if (At < 0) or (Int64(At) + Count > FRamSize) then
    raise EArgumentException.Create('the bytes do not fit in the RAM');
  var I := 0;
  while (I < Count) and ((At + I) and 3 <> 0) do
  begin
    Store(Integer(At + I + RamBase), 1, Bytes[Offset + I]);
    Inc(I);
  end;
  if I + 4 <= Count then
  begin
    var M := FRam;
    var First := (At + I) shr 2;
    var Words := BytesToIntegers(Bytes, Offset + I, (Count - I) div 4);
    for var N := 0 to High(Words) do
      M[First + N] := Words[N];
    Inc(I, Length(Words) * 4);
  end;
  while I < Count do
  begin
    Store(Integer(At + I + RamBase), 1, Bytes[Offset + I]);
    Inc(I);
  end;
end;

function TMachine.ReadRam(Address: Int64; Count: Integer): TBytes;
begin
  SetLength(Result, Count);
  var At := Integer(Integer(Address) - RamBase);
  for var I := 0 to Count - 1 do
    Result[I] := (FRam[(At + I) shr 2] shr (((At + I) and 3) shl 3)) and 255;
end;

function TMachine.ReadWord(Address: Int64): Integer;
begin
  Result := Integer(FRam[Integer(Integer(Address) - RamBase) shr 2]);
end;

function TMachine.RamIndexIsZero(First, Count: Integer): Boolean;
begin
  var M := FRam;
  for var I := First to First + Count - 1 do
    if Integer(M[I]) <> 0 then
      Exit(False);
  Result := True;
end;

function TMachine.GetWords(First, Count: Integer): TArray<Integer>;
begin
  var M := FRam;
  SetLength(Result, Count);
  for var I := 0 to Count - 1 do
    Result[I] := Integer(M[First + I]);
end;

procedure TMachine.SetWordAt(Index, Value: Integer);
begin
  FRam[Index] := Value;
end;

function TMachine.SaveState: TArray<Int64>;
begin
  SetLength(Result, 64);
  for var I := 0 to 31 do
    Result[I] := FX[I];
  Result[32] := FPC;
  Result[33] := FInstRet;
  Result[34] := Ord(FMachineMode);
  Result[35] := FMStatus;
  Result[36] := FMie;
  Result[37] := FMip;
  Result[38] := FMTVec;
  Result[39] := FMScratch;
  Result[40] := FMEpc;
  Result[41] := FMCause;
  Result[42] := FMTVal;
  Result[43] := FMCounterEn;
  Result[44] := FMTimeCmp;
  Result[45] := GetTime;
  Result[46] := FIer;
  Result[47] := FLcr;
  Result[48] := FMcr;
  Result[49] := FFcr;
  Result[50] := FScr;
  Result[51] := FDivisor;
  Result[52] := Ord(FThrePending);
  Result[53] := FPlicPriority;
  Result[54] := FPlicEnable;
  Result[55] := FPlicThreshold;
  Result[56] := Ord(FPlicClaimed);
  Result[57] := FReservation;
end;

procedure TMachine.RestoreState(const S: TArray<Int64>);
begin
  for var I := 0 to 31 do
    FX[I] := Integer(S[I]);
  FPC := Integer(S[32]);
  FInstRet := S[33];
  FMachineMode := S[34] <> 0;
  FMStatus := Integer(S[35]);
  FMie := Integer(S[36]);
  FMip := Integer(S[37]);
  FMTVec := Integer(S[38]);
  FMScratch := Integer(S[39]);
  FMEpc := Integer(S[40]);
  FMCause := Integer(S[41]);
  FMTVal := Integer(S[42]);
  FMCounterEn := Integer(S[43]);
  FMTimeCmp := S[44];
  FIer := Integer(S[46]);
  FLcr := Integer(S[47]);
  FMcr := Integer(S[48]);
  FFcr := Integer(S[49]);
  FScr := Integer(S[50]);
  FDivisor := Integer(S[51]);
  FThrePending := S[52] <> 0;
  FPlicPriority := Integer(S[53]);
  FPlicEnable := Integer(S[54]);
  FPlicThreshold := Integer(S[55]);
  FPlicClaimed := S[56] <> 0;
  FReservation := Integer(S[57]);
  // mtime goes on from where it was
  FTimeBase := 0;
  FTimeBase := S[45] - GetTime;
  FWaiting := False;
  FState := TMachineState.Running;
end;

initialization
  ClockTicks := TStopwatch.Frequency div 1000000;
end.
