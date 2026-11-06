# backtick_javascript: true
# use_strict: true

# regexp matches
%x{$gvars['&'] = $gvars['~'] = $gvars['`'] = $gvars["'"] = nil}

# requires
$LOADED_FEATURES = $" = `Opal.loaded_features`
# In CRuby that array *is* the require bookkeeping: dropping a feature from
# $LOADED_FEATURES also drops the cache entry, so the next require loads the
# file again (the library/coverage specs lean on that re-require). Opal keys
# the cache by the normalized name, which is what the deleted path stands
# for once the leading "/" and the extension are dropped; the list holds
# that same normalized name, so an absolute path deletes both.
def $LOADED_FEATURES.delete(item)
  out = super
  %x{
    var name = Opal.normalize(String(item));
    delete Opal.require_table[name];
    if (name !== String(item)) {
      for (var i = self.length - 1; i >= 0; i--) {
        if (self[i] === name) self.splice(i, 1);
      }
    }
  }
  out
end
$LOAD_PATH       = $: = []

# split lines
$/ = "\n"
$, = nil
$. = 0
$0 = `Opal.platform.argv[0]`
$$ = `Opal.platform.getpid ? Opal.platform.getpid() : nil`
$? = nil
$* = ::ARGV = `Opal.platform.argv.slice(1)`

$VERBOSE = false
$DEBUG   = false
$SAFE    = 0
