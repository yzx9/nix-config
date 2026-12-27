{ lib, ... }:
{
  darwin.labels = lib.mkAfter [ "nested" ];
}
