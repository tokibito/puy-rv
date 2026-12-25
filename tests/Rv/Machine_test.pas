unit Rv.Machine_test;

// The devices, the traps and the snapshots, with small programs written as words.

// Words are cut to 32 bits
{$R-}

interface

implementation

uses
  Puy.Testing,
  Rv.Boot,
  Rv.DeviceTree,
  Rv.Machine,
  Rv.Snapshot,
  System.SysUtils;

function Load(const Words: TArray<Int64>): TMachine;
begin
  Result := TMachine.Create(1 shl 20);
  Result.UseInstructionClock(1);
  for var I := 0 to High(Words) do
    Result.SetWordAt(I, Integer(Words[I] and $FFFFFFFF));
end;

function TextOf(Machine: TMachine): string;
begin
  Result := TEncoding.UTF8.GetString(Machine.TakeOutput);
end;

[Test]
procedure WritesToTheUart;
begin
  // lui t0,0x10000; li t1,'H'; sb t1,0(t0); li t1,'i'; sb t1,0(t0); wfi
  var Machine := Load([$100002B7, $04800313, $00628023, $06900313, $00628023, $10500073]);
  Machine.Run(100);
  Assert(Machine.Waiting);
  Assert(TextOf(Machine) = 'Hi');
  Assert(Machine.InstructionCount = 6);
end;

[Test]
procedure ReadsFromTheUart;
begin
  // lui t0,0x10000; 1: lbu t1,5(t0); andi t1,t1,1; beqz t1,1b; lbu a0,0(t0); wfi
  var Machine := Load([$100002B7, $0052C303, $00137313, $FE030CE3, $0002C503, $10500073]);
  Machine.Run(100);
  Assert(not Machine.Waiting);
  Machine.Receive([65], 1);
  Machine.Run(100);
  Assert(Machine.Waiting);
  Assert(Machine.Registers[10] = 65);
  Assert(Machine.PendingInput = 0);
end;

[Test]
procedure PowersOffAndReboots;
begin
  // lui t0,0x11100; lui t1,5; addi t1,t1,0x555; sw t1,0(t0)
  var Machine := Load([$111002B7, $00005337, $55530313, $0062A023]);
  Machine.Run(100);
  Assert(Machine.State = TMachineState.PoweredOff);
  // lui t1,7; addi t1,t1,0x777
  Machine := Load([$111002B7, $00007337, $77730313, $0062A023]);
  Machine.Run(100);
  Assert(Machine.State = TMachineState.Rebooting);
end;

[Test]
procedure TheTimerInterruptsWfi;
begin
  var Machine := Load(
    [
      $00000297, // auipc t0,0
      $04028293, // addi t0,t0,64
      $30529073, // csrw mtvec,t0
      $11004337, // lui t1,0x11004     (mtimecmp)
      $1F400393, // li t2,500
      $00032223, // sw x0,4(t1)
      $00732023, // sw t2,0(t1)
      $08000393, // li t2,0x80
      $3043A073, // csrs mie,t2
      $30046073, // csrsi mstatus,8
      $10500073, // wfi
      $00100513, // li a0,1
      $0000006F, // j .
      0,
      0,
      0,
      $342025F3, // csrr a1,mcause
      $34102673, // csrr a2,mepc
      $30401073, // csrw mie,x0
      $30200073 // mret
    ]
  );
  Machine.Run(100);
  Assert(Machine.Waiting);
  var Left := Machine.MicrosecondsToTimer;
  Assert((Left > 450) and (Left < 500));
  Machine.SkipTime(Left);
  Machine.Run(100);
  Assert(not Machine.Waiting);
  Assert(Machine.Registers[11] = -2147483641);
  Assert(Machine.Registers[12] = Integer(-2147483648 + 11 * 4));
  Assert(Machine.Registers[10] = 1);
end;

[Test]
procedure FaultsReachTheHandler;
begin
  var Machine := Load(
    [
      $00000297, // auipc t0,0
      $02028293, // addi t0,t0,32
      $30529073, // csrw mtvec,t0
      $00002503, // lw a0,0(x0): nothing is there
      0,
      0,
      0,
      0,
      $342025F3, // csrr a1,mcause
      $34102673, // csrr a2,mepc
      $10500073 // wfi
    ]
  );
  Machine.Run(100);
  Assert(Machine.Registers[11] = 5);
  Assert(Machine.Registers[12] = Integer(-2147483648 + 12));
  // Without a handler in the RAM the machine fails instead of looping
  Machine := Load([$00002503]);
  Machine.Run(100);
  Assert(Machine.State = TMachineState.Failed);
end;

[Test]
procedure RunsCodeThatChangesItself;
begin
  // Runs `li a0,1` at 1:, writes `li a0,2` over it and runs it again
  var Machine := Load(
    [
      $00000297, // auipc t0,0
      $00200337, // lui t1,0x200
      $51330313, // addi t1,t1,0x513   (li a0,2)
      $00100513, // 1: li a0,1
      $00150593, // addi a1,a0,1
      $0062A623, // sw t1,12(t0)
      $0000100F, // fence.i
      $00300613, // li a2,3
      $FEC596E3, // bne a1,a2,1b
      $10500073 // wfi
    ]
  );
  Machine.Run(100);
  Assert(Machine.Waiting);
  Assert(Machine.Registers[10] = 2);
end;

[Test]
procedure TheDeviceTreeIsWellFormed;
var
  T: TBytes;

  function Get(At: Integer): Int64;
  begin
    Result := (Int64(T[At]) shl 24) or (T[At + 1] shl 16) or (T[At + 2] shl 8) or T[At + 3];
  end;

begin
  T := BuildDeviceTree(1 shl 26, 'console=ttyS0');
  Assert(Get(0) = $D00DFEED);
  Assert(Get(4) = Length(T));
  // The blocks begin with a node, end with the end token, and the strings follow them
  Assert(Get(Integer(Get(8))) = 1);
  Assert(Get(8) + Get(36) = Get(12));
  Assert(Get(Integer(Get(12)) - 4) = 9);
  Assert(Get(12) + Get(32) = Length(T));
end;

[Test]
procedure ASnapshotGoesOnWhereItWasTaken;
begin
  // 1: addi a0,a0,1; sw a0,1024(t0); j 1b
  var Words: TArray<Int64> := [$00000297, $00150513, $40A2A023, $FF9FF06F];
  var Machine := Load(Words);
  Machine.Run(1000);
  var Console: TBytes;
  var Copy_ := LoadSnapshot(SaveSnapshot(Machine, [72, 105]), Console);
  Assert(TEncoding.UTF8.GetString(Console) = 'Hi');
  Assert(Copy_.InstructionCount = Machine.InstructionCount);
  Assert(Copy_.PC = Machine.PC);
  Copy_.UseInstructionClock(1);
  Machine.Run(1000);
  Copy_.Run(1000);
  Assert(Copy_.Registers[10] = Machine.Registers[10]);
  Assert(Copy_.ReadWord(RamBase + 1024) = Machine.ReadWord(RamBase + 1024));
end;

end.
