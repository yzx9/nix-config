{ lib, ... }:
{
  labels = lib.mkAfter [ "inherited" ];
}
