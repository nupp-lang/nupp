def epoch:
  if . == null or . == "" then null else fromdateiso8601 end;

def decimal($scale):
  . as $value
  | (. * $scale) as $scaled
  | ($scaled | floor) as $below
  | if $scaled == $below + 0.5 then
      # The fused operation retains which side of the boundary the input was on.
      fma($value; $scale; -$scaled) as $residual
      | if $residual > 0 or ($residual == 0 and $below % 2 != 0)
        then ($below + 1) / $scale else $below / $scale end
    else ($scaled | round) / $scale end;
