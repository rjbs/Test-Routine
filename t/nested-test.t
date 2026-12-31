use strict;
use warnings;

# GH#15: a `test` declared inside another test's body is not run.
#
# `test` adds a method to the metaclass of its caller.  From inside a test
# body, its caller is the package the file is in, which is a role; and the
# tests are run from a class composed from that role, whose methods were
# taken when the class was made — before any test ran.  So the new test was
# in the role and not in the class, and nothing ran it.
#
# The output is checked, not just a counter, because the issue is about the
# test appearing in the output at all.  Run as a child, and captured, because
# the tests here are the tests being run.

use Test::More;
use File::Temp;
use File::Spec;

# The scripts below are run as their own programs, so they need this library
# on their own @INC.
my @inc = grep { !ref $_ and -d $_ } @INC;

my $script = <<'END';
use Test::Routine;
use Test::More;
use Test::Routine::Util;

test "parent test" => sub {
  my $x = 1;
  is($x, 1, "x is 1");

  test "should be subtest" => sub {
    is($x, 5, "x is 5");
  };
};

run_me;
done_testing;
END

my $tmp = File::Temp::tempdir(CLEANUP => 1);
my $file = File::Spec->catfile($tmp, 'nested.t');
open my $fh, '>', $file or die "opening $file: $!";
print $fh $script;
close $fh or die "closing $file: $!";

my $output = qx{ $^X @{[ map { "-I$_" } @inc ]} "$file" 2>&1 };
my $status = $?;

like( $output, qr/^\s*# should be subtest$/m,
      'the test declared inside the other is run' );
like( $output, qr/not ok 1 - x is 5/,
      'and its own assertion runs and reports what it found' );
like( $output, qr/ok 1 - x is 1/,
      "the outer test's own assertion still runs" );
like( $output, qr/not ok 2 - should be subtest/,
      "the inner test counts in the outer test's plan" );
like( $output, qr/1\.\.2/,
      "and the outer test's plan says two tests ran" );

# The script's own tests fail — x is 5 when x is 1 — so it exits nonzero, and
# that's the point: the inner test ran and said what it found.
isnt( $status >> 8, 127, 'the script ran, rather than failing to start' )
  or diag $output;

# Three deep, because a test declared in a test declared in a test is the
# same problem again, and the fix shouldn't be a special case for one level.
my $deeper = <<'END';
use Test::Routine;
use Test::More;
use Test::Routine::Util;

test "parent" => sub {
  pass "parent ran";

  test "child" => sub {
    pass "child ran";

    test "grandchild" => sub {
      pass "grandchild ran";
    };
  };
};

run_me;
done_testing;
END
my $deep_file = File::Spec->catfile($tmp, 'deep.t');
open my $deep_fh, '>', $deep_file or die "opening $deep_file: $!";
print $deep_fh $deeper;
close $deep_fh or die "closing $deep_file: $!";

my $deep_output = qx{ $^X @{[ map { "-I$_" } @inc ]} "$deep_file" 2>&1 };
for my $name (qw(parent child grandchild)) {
  like( $deep_output, qr/ok \d+ - \Q$name\E ran/, "$name ran" );
}

# NoSubtest runs the same tests without the outer subtest, so it gets the same
# fix; it's a subclass, and _run_tests is where the fix is.
my $nosubtest = <<'END';
use Test::Routine;
use Test::Routine::Compositor;
use Test::Routine::Runner::NoSubtest;
use Test::More;
use Test::Routine::Util;

test "parent" => sub {
  pass "parent ran";
  test "child" => sub { pass "child ran" };
};

Test::Routine::Runner::NoSubtest->new({
  description   => 'nosubtest',
  instance_from => Test::Routine::Compositor->instance_builder('main'),
})->run;

done_testing;
END
my $nosub_file = File::Spec->catfile($tmp, 'nosubtest.t');
open my $nosub_fh, '>', $nosub_file or die "opening $nosub_file: $!";
print $nosub_fh $nosubtest;
close $nosub_fh or die "closing $nosub_file: $!";

my $nosub_output = qx{ $^X @{[ map { "-I$_" } @inc ]} "$nosub_file" 2>&1 };
for my $name (qw(parent child)) {
  like( $nosub_output, qr/ok \d+ - \Q$name\E ran/, "$name ran under NoSubtest" );
}

# And a test declared inside a body is still subject to TEST_METHOD, as one
# declared at the top level is.  t/method-filter.t covers the top level; this
# is the new one.
my $filtered = <<'END';
use Test::Routine;
use Test::More;
use Test::Routine::Util;

test "a must run" => sub { pass "must ran" };

test "outer" => sub {
  test "not to run" => sub { fail "should not have run" };
};

local $ENV{TEST_METHOD} = 'a must run';
run_me;
done_testing;
END
my $filter_file = File::Spec->catfile($tmp, 'filtered.t');
open my $filter_fh, '>', $filter_file or die "opening $filter_file: $!";
print $filter_fh $filtered;
close $filter_fh or die "closing $filter_file: $!";

my $filter_output = qx{ $^X @{[ map { "-I$_" } @inc ]} "$filter_file" 2>&1 };
like( $filter_output, qr/ok \d+ - must ran/, 'the filtered test ran' );
unlike( $filter_output, qr/should not have run/,
        'the one TEST_METHOD does not match did not run' );

done_testing;
