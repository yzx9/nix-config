{ lib, ... }:
{
  labels = lib.mkAfter [ "overridden" ];
}
