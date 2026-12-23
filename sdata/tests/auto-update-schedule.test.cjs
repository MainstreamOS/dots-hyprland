// Run with node --test. When automatic updates are due: the slot arithmetic in
// AutoUpdateSchedule.js, in each time zone the checks name. The service test runs the same
// checks in the shell's own engine.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {test} = require('node:test');

const source = path.resolve(__dirname, '../../dots/.config/quickshell/ii/services/settings/AutoUpdateSchedule.js');
const cases = path.resolve(__dirname, 'auto-update-service/schedule-cases.js');

function load(file) {
    const context = vm.createContext({});
    vm.runInContext(fs.readFileSync(file, 'utf8').replace(/^\.pragma library\s*/, ''), context);
    return context;
}

const suite = load(cases);
const groups = suite.groups;

for (const zone of Object.keys(groups)) {
    for (const check of groups[zone]) {
        test(`${zone}: ${check.name}`, () => {
            // Dates follow TZ from the moment it is set.
            process.env.TZ = zone;
            assert.ok(suite.zoneInEffect(zone), `dates are in ${zone}`);
            check.run(load(source), (condition, what) => assert.ok(condition, what));
        });
    }
}
