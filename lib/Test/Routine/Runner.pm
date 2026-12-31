use v5.12.0;
package Test::Routine::Runner;
# ABSTRACT: tools for running Test::Routine tests

use Moose;

=head1 OVERVIEW

A Test::Routine::Runner takes a callback for building test instances, then uses
it to build instances and run the tests on it.  The Test::Routine::Runner
interface is still undergoing work, but the Test::Routine::Util exports for
running tests, described in L<Test::Routine|Test::Routine/Running Tests>, are
more stable.  Please use those instead, unless you are willing to deal with
interface breakage.

=cut

use Carp qw(confess croak);
use Scalar::Util qw(reftype);
use Test2::API 1.302045 ();
use Try::Tiny;

use Moose::Util::TypeConstraints;

use namespace::clean;

subtype 'Test::Routine::_InstanceBuilder', as 'CodeRef';
subtype 'Test::Routine::_Instance',
  as 'Object',
  where { $_->does('Test::Routine::Common') };

coerce 'Test::Routine::_InstanceBuilder',
  from 'Test::Routine::_Instance',
  via  { my $instance = $_; sub { $instance } };

has _instance_builder => (
  is  => 'ro',
  isa => 'Test::Routine::_InstanceBuilder',
  coerce   => 1,
  traits   => [ 'Code' ],
  init_arg => 'instance_from',
  required => 1,
  handles  => {
    'build_test_instance' => 'execute_method',
  },
);

has description => (
  is  => 'ro',
  isa => 'Str',
  required => 1,
);

sub _get_tests {
  my ($self, $test_instance) = @_;

  my @tests = grep { Moose::Util::does_role($_, 'Test::Routine::Test::Role') }
              $test_instance->meta->get_all_methods;

  return [ $self->_ordered( $self->_filtered(@tests) ) ];
}

# TEST_METHOD, applied to every test that is run, including one declared while
# another is running.  It is read here each time rather than once, because
# $ENV{TEST_METHOD} may be local to a block, and a test declared in such a
# block is read after it.
sub _filtered {
  my ($self, @tests) = @_;

  my $re = $ENV{TEST_METHOD};
  return @tests unless length $re;

  my $filter = try { qr/$re/ } # compile the the regex separately ...
      catch { croak("TEST_METHOD ($re) is not a valid regular expression: $_") };
  $filter = qr/\A$filter\z/;  # ... so it can't mess with the anchoring

  return grep { $_->description =~ $filter } @tests;
}

# As a side note, I wonder whether there is any way to format the code below
# to not look stupid. -- rjbs, 2010-09-28
sub _ordered {
  my ($self, @tests) = @_;
  return sort {
       $a->_origin->{file} cmp $b->_origin->{file}
    || $a->_origin->{nth}  <=> $b->_origin->{nth}
  } @tests;
}

sub _run_tests {
  my ($self, $test_instance, $ordered_tests) = @_;

  # The tests to run are taken from a list made before any of them ran, so a
  # test declared inside another test's body isn't in it.  `test` adds a method
  # to the metaclass of its caller, which is the role the tests come from, and
  # the list was already made from that role.  So after each test, look again,
  # and run whatever has appeared.  See GH#15.
  my @remaining = @$ordered_tests;
  my %seen = map { $_->name => 1 } @remaining;

  while (@remaining) {
    my $test = shift @remaining;

    my $ctx = Test2::API::context;
    if (my $reason = $test->skip_reason($test_instance)) {
      $ctx->skip($test->name, $reason);
    } else {
      $test_instance->run_test( $test );
    }

    $ctx->release;

    for my $more ($self->_filtered($self->_tests_of_the_roles($test_instance))) {
      next if $seen{ $more->name }++;
      # Where it goes in the rest is by its origin, as the whole list is.
      my $at = 0;
      while ($at < @remaining and _before($remaining[$at], $more)) {
        $at++;
      }
      splice @remaining, $at, 0, $more;
    }
  }
}

# Whether one test comes before another, as the whole list is ordered: by the
# file it was declared in, then by the order it was declared in.
sub _before {
  my ($one, $other) = @_;
  my $by_file = $one->_origin->{file} cmp $other->_origin->{file};
  return $by_file < 0 if $by_file;
  return $one->_origin->{nth} <=> $other->_origin->{nth} < 0;
}

# The tests of the roles the test instance composes.  A class composes a role's
# methods when it is made, so a test added to a role afterwards is in the role
# and not in the composed class's own methods; this is how it is found.
sub _tests_of_the_roles {
  my ($self, $test_instance) = @_;

  my @roles = grep { ref $_ } $test_instance->meta->calculate_all_roles;

  my @tests;
  for my $role (@roles) {
    for my $name ($role->get_method_list) {
      my $method = $role->get_method($name);
      push @tests, $method
        if $method && Moose::Util::does_role($method, 'Test::Routine::Test::Role');
    }
  }

  return @tests;
}

sub run {
  my ($self) = @_;

  my $test_instance = $self->build_test_instance;

  my $ordered_tests = $self->_get_tests($test_instance);

  Test2::API::run_subtest($self->description, sub {
    $self->_run_tests($test_instance, $ordered_tests);
  });
}

1;
