unit Rv.Snapshot;

// The state of a machine as bytes, compressed with Zstandard. Inside:
//
//   8 bytes   the magic number 'PUYRVSN1'
//   4 bytes   the size of the RAM
//   4 bytes   the count of the numbers of the state, then 8 bytes for each (TMachine.SaveState)
//   4 bytes   the length of the text, then the text: the end of what the console showed
//   the pages of the RAM that are not all zeros: 4 bytes for the number of the page, then its
//   4096 bytes; the number -1 ends them
//
// The numbers are little-endian.

// Words are cut to 32 bits
{$R-}

interface

uses
  Rv.Machine,
  System.SysUtils;

type
  ESnapshotError = class(Exception);

function SaveSnapshot(Machine: TMachine; const Console: TBytes): TBytes;
function LoadSnapshot(const Bytes: TBytes; out Console: TBytes): TMachine;

implementation

uses
  Puy.Zstd;

const
  Magic = 'PUYRVSN1';
  PageWords = 1024;

procedure Put32(var B: TBytes; var At: Integer; Value: Integer);
begin
  B[At] := Value and 255;
  B[At + 1] := (Value shr 8) and 255;
  B[At + 2] := (Value shr 16) and 255;
  B[At + 3] := (Value shr 24) and 255;
  Inc(At, 4);
end;

function Get32(const B: TBytes; var At: Integer): Integer;
begin
  if At + 4 > Length(B) then
    raise ESnapshotError.Create('the snapshot is cut short');
  Result := B[At] or (Integer(B[At + 1]) shl 8) or (Integer(B[At + 2]) shl 16) or
      (Integer(B[At + 3]) shl 24);
  Inc(At, 4);
end;

function SaveSnapshot(Machine: TMachine; const Console: TBytes): TBytes;
begin
  var State := Machine.SaveState;
  var Pages := Machine.RamSize div (PageWords * 4);
  var Used: TArray<Boolean>;
  SetLength(Used, Pages);
  var Count := 0;
  for var P := 0 to Pages - 1 do
    if not Machine.RamIndexIsZero(P * PageWords, PageWords) then
    begin
      Used[P] := True;
      Inc(Count);
    end;
  var Raw: TBytes;
  SetLength(Raw, 24 + Length(State) * 8 + Length(Console) + Count * (PageWords * 4 + 4));
  var At := 0;
  for var C in Magic do
  begin
    Raw[At] := Ord(C);
    Inc(At);
  end;
  Put32(Raw, At, Machine.RamSize);
  Put32(Raw, At, Length(State));
  for var Value in State do
  begin
    Put32(Raw, At, Integer(Value and $FFFFFFFF));
    Put32(Raw, At, Integer(Value shr 32));
  end;
  Put32(Raw, At, Length(Console));
  for var B in Console do
  begin
    Raw[At] := B;
    Inc(At);
  end;
  for var P := 0 to Pages - 1 do
    if Used[P] then
    begin
      Put32(Raw, At, P);
      for var I := P * PageWords to (P + 1) * PageWords - 1 do
        Put32(Raw, At, Machine.GetWordAt(I));
    end;
  Put32(Raw, At, -1);
  ZstdCompress(Raw, Result);
end;

function LoadSnapshot(const Bytes: TBytes; out Console: TBytes): TMachine;
begin
  var Raw: TBytes;
  ZstdDecompress(Bytes, Raw);
  if (Length(Raw) < 24) or (TEncoding.UTF8.GetString(Copy(Raw, 0, 8)) <> Magic) then
    raise ESnapshotError.Create('not a snapshot of this version of puy-rv');
  var At := 8;
  Result := TMachine.Create(Get32(Raw, At));
  var State: TArray<Int64>;
  SetLength(State, Get32(Raw, At));
  for var I := 0 to High(State) do
  begin
    var Low := Int64(Get32(Raw, At)) and $FFFFFFFF;
    State[I] := Low or (Int64(Get32(Raw, At)) shl 32);
  end;
  Result.RestoreState(State);
  var TextLength := Get32(Raw, At);
  Console := Copy(Raw, At, TextLength);
  Inc(At, TextLength);
  while True do
  begin
    var Page := Get32(Raw, At);
    if Page < 0 then
      Break;
    if At + PageWords * 4 > Length(Raw) then
      raise ESnapshotError.Create('the snapshot is cut short');
    Result.WriteRam(RamBase + Int64(Page) * (PageWords * 4), Raw, At, PageWords * 4);
    Inc(At, PageWords * 4);
  end;
end;

end.
